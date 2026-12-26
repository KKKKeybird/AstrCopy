import Foundation

/// Each worker runs on a background task and owns a single SQLite connection.
final class CopyWorker {
    typealias Report = @Sendable (ProgressInfo) -> Void
    typealias Ask = @Sendable (String) async -> Transfer.Collision

    struct Receipt: Codable {
        let source: Fingerprint
        let parent: FileID
        var name: String
        let temporary: String
        var created: FileID?
        var published: Fingerprint?

        func validate() throws {
            let token = temporary.dropFirst(".safecopy-".count).dropLast(".part".count)
            guard !name.isEmpty, name != "..", name != ".", !name.contains("/"),
                  !name.utf8.contains(0), let uuid = UUID(uuidString: String(token)),
                  temporary == ".safecopy-" + uuid.uuidString + ".part" else {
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
    private var last = Date.distantPast
    private var baseline: Int64 = 0
    private let started = Date.now
    private var activeSince: Date?
    private var activity: NSObjectProtocol?
    var progress = ProgressInfo()

    private init(job: Transfer, locations: Locations, journal: Journal, interval: TimeInterval, ask: @escaping Ask, report: @escaping Report) {
        self.job = job
        self.locations = locations
        self.journal = journal
        self.ask = ask
        self.report = report
        self.interval = interval
    }

    @concurrent
    static func run(_ request: Transfer, storage: URL = Transfer.storage,
                    interval: TimeInterval = 0.2, ask: @escaping Ask = { _ in .skip },
                    report: @escaping Report = { _ in }) async throws -> ProgressInfo {
        try Task.checkCancellation()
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
        try job.save(in: storage)
        let current = try Locations.read(job)
        guard job.locations?.matches(current) == true else { throw CopyIssue("存储位置发生变化") }
        let journal = try Journal(database)
        let worker = CopyWorker(job: job, locations: current, journal: journal, interval: interval, ask: ask, report: report)
        let result = try await worker.execute()
        if result.failures == 0 {
            try FinishedTransfer(job: job, result: result, date: .now).save(in: storage)
            try? journal.compact()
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
        activeSince = .now
        send(force: true)
        var stack = [Destination(url: job.destination, id: locations.target.root)]
        var processed: Int64 = 0
        while processed < plan.entries {
            let page = try journal.page(after: processed)
            guard !page.isEmpty else { throw CopyIssue("本地清单缺少记录") }
            for item in page {
                try Task.checkCancellation()
                guard item.id == processed + 1, item.depth >= 0, item.depth < stack.count,
                      locations.sources.indices.contains(item.root) else {
                    throw CopyIssue("本地清单顺序异常")
                }
                while stack.count > item.depth + 1 { try finishDirectory(stack.removeLast()) }
                let parent = stack[item.depth]
                try await visit(item, parent: parent, stack: &stack)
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
                try Scan.walk(source, excluding: locations.target.root) { url, depth, info, unsupported in
                    inventory.entries += 1
                    let folder = (info.st_mode & S_IFMT) == S_IFDIR
                    let item = PlanItem(id: inventory.entries, root: root, depth: depth, url: url,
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
            progress.speed = Double(max(0,progress.written - baseline)) / seconds
            baseline = progress.written
            last = now
        }
        progress.elapsed = now.timeIntervalSince(started)
        if let activeSince, now.timeIntervalSince(activeSince) > 1.5, progress.fraction > 0.002 {
            progress.remaining = now.timeIntervalSince(activeSince) * (1 / progress.fraction - 1)
        }
        if progress.stage == "完成" || progress.stage == "部分失败" {
            progress.speed = 0
            progress.remaining = nil
        }
        report(progress)
    }

    func activityOn() {
        guard activity == nil else { return }
        let options: ProcessInfo.ActivityOptions = job.stayAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep
        activity = ProcessInfo.processInfo.beginActivity(options: options, reason: "SafeCopy 文件传输")
    }

    func activityOff() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    func record(_ item: PlanItem, _ status: ResultRow.Status, _ message: String, at url: URL? = nil) throws {
        let row = ResultRow(id: item.id, source: item.url.path, target: url?.path, size: item.bytes,
                            status: status, message: message)
        try journal.record(row)
        switch status {
        case .failed: progress.failures += 1
        case .skipped:
            progress.skipped += 1
            progress.skippedBytes += item.bytes
        case .copied: progress.complete += 1
        }
        if status != .copied, progress.messages.count < 100 {
            progress.messages.append(item.url.path + " · " + message)
        }
        if progress.recent.count >= 15 { progress.recent.removeFirst() }
        progress.recent.append(row)
        send()
    }
}
