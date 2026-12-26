import Foundation

/// Each worker runs on a background task and owns a single SQLite connection.
final class CopyWorker {
    typealias Report = @Sendable (ProgressInfo) -> Void
    typealias Ask = @Sendable (Conflict) async -> Transfer.Collision

    struct Receipt: Codable {
        let source: Fingerprint
        let parent: FileID
        var name: String
        let temporary: String
        var created: FileID?
        var replaced: Fingerprint?
        var replacedChange: [Int]?
        var backup: String?
        var merged: Bool?
        var published: Fingerprint?
        var sha256: String?

        func validate() throws {
            let token = temporary.dropFirst(".safecopy-".count).dropLast(".part".count)
            guard
                backup == nil
                    || (backup != "." && backup != ".." && backup?.contains("/") == false
                        && backup?.utf8.contains(0) == false && backup != name && backup != temporary),
                !name.isEmpty, name != "..", name != ".", !name.contains("/"),
                !name.utf8.contains(0), let uuid = UUID(uuidString: String(token)),
                temporary == ".safecopy-" + uuid.uuidString + ".part"
            else {
                throw CopyIssue("任务包含无效路径，已停止")
            }
        }
    }

    struct Destination {
        let url: URL
        let id: FileID
        var source: PlanItem?
        var blocked: String?
    }

    let job: Transfer
    let journal: Journal
    let locations: Locations
    let ask: Ask
    private let report: Report
    private let interval: TimeInterval
    var limiter: RateLimiter
    private var last = Date.distantPast
    private var baseline: Int64 = 0
    private var previousVerified: Int64 = 0
    private let started = Date.now
    private var snapshotTime = Date.distantPast
    private var activity: NSObjectProtocol?
    var progress = ProgressInfo()
    var skipReason = "已跳过重名项目"

    private init(
        job: Transfer, locations: Locations, journal: Journal, interval: TimeInterval, ask: @escaping Ask,
        report: @escaping Report
    ) {
        self.job = job
        self.locations = locations
        self.journal = journal
        self.ask = ask
        self.report = report
        self.interval = interval
        progress.verification = job.verificationMode
        limiter = RateLimiter(mebibytes: job.limitMiB)
    }

    @concurrent
    static func run(
        _ request: Transfer, storage: URL = Transfer.storage,
        interval: TimeInterval = 0.2, ask: @escaping Ask = { _ in .skip },
        report: @escaping Report = { _ in }
    ) async throws -> ProgressInfo {
        try Task.checkCancellation()
        let lease = try JobLease(request, storage: storage)
        defer { withExtendedLifetime(lease) {} }
        let manager = FileManager.default
        let record = request.url(in: storage, suffix: ".json")
        let database = request.url(in: storage, suffix: ".sqlite")
        guard !manager.fileExists(atPath: request.url(in: storage, suffix: ".done").path) else {
            throw CopyIssue("该任务已完成，请新建任务")
        }
        let original: Transfer
        if manager.fileExists(atPath: record.path) {
            original = try JSONDecoder().decode(Transfer.self, from: Data(contentsOf: record))
            guard original.id == request.id else { throw CopyIssue("任务记录不匹配") }
        } else {
            guard !manager.fileExists(atPath: database.path) else { throw CopyIssue("任务信息缺失，请另建任务") }
            original = request
        }
        let job = try await original.pinned()
        let internalPath = try Disk.canonical(storage).path + "/"
        guard
            !job.sources.contains(where: {
                internalPath.hasPrefix($0.path + "/") || ($0.path + "/").hasPrefix(internalPath)
            }),
            !(job.destination.path + "/").hasPrefix(internalPath)
        else {
            throw CopyIssue("来源或目标与 AstrCopy 任务记录目录重叠，请另选文件夹。")
        }
        try job.save(in: storage)
        let current = try Locations.read(job)
        guard job.locations?.matches(current) == true else { throw CopyIssue("存储位置发生变化") }
        let journal = try Journal(database)
        let worker = CopyWorker(
            job: job, locations: current, journal: journal, interval: interval, ask: ask, report: report)
        var result: ProgressInfo
        do {
            result = try await worker.execute()
        } catch {
            try? journal.put("lastProgress", worker.progress)
            throw error
        }
        if result.failures == 0 {
            if job.move == true {
                result.moveState = result.skipped == 0 ? .pending : .retained
            }
            var finishedJob = job
            finishedJob.locations = current
            try FinishedTransfer(job: finishedJob, result: result, date: .now).save(in: storage)
            if result.moveState != .pending { try? journal.compact() }
        } else {
            try? journal.put("lastProgress", result)
        }
        return result
    }

    private func execute() async throws -> ProgressInfo {
        activityOn()
        defer { activityOff() }
        let plan = try inventory()
        progress.total = plan.bytes
        progress.count = plan.files
        progress.stage = "准备复制"
        send(force: true)
        var stack = [Destination(url: job.destination, id: locations.target.root)]
        var location = PlanLocation()
        var processed: Int64 = 0
        while processed < plan.entries {
            let page = try journal.page(after: processed)
            guard !page.isEmpty else { throw CopyIssue("本地清单缺少记录") }
            for item in page {
                try Task.checkCancellation()
                guard item.id == processed + 1, item.depth >= 0, item.depth < stack.count,
                    locations.sources.indices.contains(item.root)
                else {
                    throw CopyIssue("本地清单顺序异常")
                }
                while stack.count > item.depth + 1 { try finishDirectory(stack.removeLast()) }
                let parent = stack[item.depth]
                let live = try location.resolve(item, sources: job.sources)
                try await visit(live, parent: parent, stack: &stack)
                processed = item.id
            }
        }
        while stack.count > 1 { try finishDirectory(stack.removeLast()) }
        try Task.checkCancellation()
        guard locations.matches(try Locations.read(job)) else {
            throw CopyIssue("任务结束时存储位置发生变化，需核对结果")
        }
        progress.stage = progress.failures > 0 ? "部分失败" : "完成"
        send(force: true)
        return progress
    }

    private func inventory() throws -> Inventory {
        if let inventory: Inventory = try journal.get("inventory") { return inventory }
        try journal.exec("BEGIN IMMEDIATE")
        do {
            var inventory = Inventory()
            for (root, source) in job.sources.enumerated() {
                try Scan.walk(
                    source, excluding: locations.target.root,
                    openPlaceholderDirectory: { url in
                        progress.stage = "等待云盘载入目录"
                        progress.path = url.path
                        send(force: true)
                        return true
                    }
                ) { url, depth, info, unsupported in
                    progress.stage = "正在扫描"
                    inventory.entries += 1
                    let folder = (info.st_mode & S_IFMT) == S_IFDIR
                    let item = PlanItem(
                        id: inventory.entries, root: root, depth: depth, url: url,
                        stamp: Fingerprint(info), folder: folder, unsupported: unsupported)
                    if !folder {
                        inventory.files += 1
                        inventory.bytes += item.bytes
                        progress.total = inventory.bytes
                        progress.count = inventory.files
                    }
                    try journal.add(item)
                    send()
                }
            }
            try journal.put("inventory", inventory)
            try journal.exec("COMMIT")
            return inventory
        } catch {
            try? journal.exec("ROLLBACK")
            throw error
        }
    }

    func send(force: Bool = false) {
        let now = Date.now
        let seconds = now.timeIntervalSince(last)
        guard force || seconds >= interval else { return }
        if seconds >= 0.2 {
            let verifying = progress.phaseIsVerification
            let bytes = verifying ? progress.verified - previousVerified : progress.written - baseline
            progress.speed = Double(max(0, bytes)) / seconds
            previousVerified = progress.verified
            baseline = progress.written
            last = now
        }
        progress.elapsed = now.timeIntervalSince(started)
        // Estimate the current file/phase independently. Verification and
        // copying can run at very different rates, especially from a NAS.
        progress.remaining = nil
        if let size = progress.currentSize, let offset = progress.currentBytes, progress.speed > 0,
            offset > 0, offset < size, progress.stage == "正在复制" || progress.phaseIsVerification
        {
            progress.remaining = Double(size - offset) / progress.speed
        }
        if progress.stage == "完成" || progress.stage == "部分失败" {
            progress.speed = 0
            progress.remaining = nil
        }
        if now.timeIntervalSince(snapshotTime) >= 2.0, progress.stage != "正在扫描" {
            snapshotTime = now
            try? journal.put("lastProgress", progress)
        }
        report(progress)
    }

    func activityOn() {
        guard activity == nil else { return }
        let options: ProcessInfo.ActivityOptions =
            job.stayAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep
        activity = ProcessInfo.processInfo.beginActivity(options: options, reason: "AstrCopy 文件传输")
    }

    func activityOff() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    func record(
        _ item: PlanItem, _ status: ResultRow.Status, _ message: String, at url: URL? = nil, hash: String? = nil,
        action: ResultRow.Action? = nil, reused: Int64? = nil
    ) throws {
        let row = ResultRow(
            id: item.id, source: item.url.path, target: url?.path, size: item.bytes,
            status: status, message: message, sha256: hash,
            action: action ?? (status == .failed ? .failed : .skipped),
            verification: job.verificationMode, completedAt: .now, reusedBytes: reused)
        try journal.record(row)
        switch status {
        case .failed: progress.failures += 1
        case .skipped:
            progress.skipped += 1
            progress.skippedBytes += item.bytes
        case .copied, .unchecked, .sizeOnly: progress.complete += 1
        }
        if status == .skipped || status == .failed, progress.messages.count < 100 {
            progress.messages.append(item.url.path + " · " + message)
        }
        progress.include(row)
        send()
    }
}
