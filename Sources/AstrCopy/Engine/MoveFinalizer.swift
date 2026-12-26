import CryptoKit
import Foundation

/// A completed transfer grants no permission to remove anything.
/// This separate entry point is invoked only from the confirmation sheet.
enum MoveFinalizer {
    private struct Pair {
        let item: PlanItem
        let source: URL
        let target: URL
        let receipt: CopyWorker.Receipt
        let sourceID: FileID
        let targetID: FileID
        let fullAttributes: Bool
    }

    private struct Check: Codable, Equatable {
        let source: Fingerprint
        let target: Fingerprint
        let changes: [Int]
        init(_ s: stat, _ t: stat) {
            source = Fingerprint(s)
            target = Fingerprint(t)
            changes = [
                s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec, t.st_ctimespec.tv_sec, t.st_ctimespec.tv_nsec,
            ]
        }
    }

    @concurrent
    static func finish(
        _ request: Transfer, storage: URL, remove: Bool,
        report: @Sendable (String) -> Void = { _ in },
        cloudState: @Sendable (URL) throws -> CloudFiles.State = CloudFiles.State.read
    ) async throws -> ProgressInfo {
        let lease = try JobLease(request, storage: storage)
        defer { withExtendedLifetime(lease) {} }
        let saved = try JSONDecoder()
            .decode(FinishedTransfer.self, from: Data(contentsOf: request.url(in: storage, suffix: ".done")))
        let job = saved.job
        var result = saved.result
        guard job.id == request.id, job.sources == request.sources, job.destination == request.destination,
            job.move == true, job.verificationMode == request.verificationMode,
            job.verificationMode == (result.verification ?? .strict), result.moveState == .pending,
            result.failures == 0, result.skipped == 0, result.complete == result.count,
            result.verified == (job.verificationMode.readsContent ? result.total : 0),
            let endpoints = job.locations
        else { throw CopyIssue("没有可确认的完整移动任务。") }
        let db = try Journal(job.url(in: storage, suffix: ".sqlite"))
        func persist(_ status: ProgressInfo.MoveState) throws {
            result.moveState = status
            try FinishedTransfer(job: job, result: result, date: saved.date).save(in: storage)
        }
        guard remove else {
            try persist(.retained)
            try? db.compact()
            return result
        }
        let current = try Locations.read(job)
        guard endpoints.matches(current), zip(endpoints.sources, current.sources).allSatisfy({ $0.matches($1) }),
            let plan: Inventory = try db.get("inventory"), plan.entries > 0, plan.files == result.complete,
            plan.bytes == result.total
        else { throw CopyIssue("设备、来源或清单发生变化，未清理来源。") }
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "核对移动来源")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var last = ContinuousClock.now
        func walk(removing: Bool) throws {
            var stack: [Pair] = []
            var cursor: Int64 = 0
            var files = 0
            var root = -1
            var location = PlanLocation()
            func finishDirectory(_ folder: Pair) throws {
                if removing { try erase(folder, db: db) }
            }
            while cursor < plan.entries {
                let rows = try db.page(after: cursor)
                guard !rows.isEmpty else { throw CopyIssue("缺少移动清单") }
                for row in rows {
                    try Task.checkCancellation()
                    guard row.id == cursor + 1, row.id <= plan.entries, row.depth >= 0, row.depth <= stack.count,
                        row.unsupported == nil,
                        let receipt: CopyWorker.Receipt = try db.get(row.key), let created = receipt.created,
                        receipt.source == row.stamp
                    else { throw CopyIssue("移动清单与复制记录不符") }
                    try receipt.validate()
                    while stack.count > row.depth { try finishDirectory(stack.removeLast()) }
                    let live = try location.resolve(row, sources: job.sources)
                    if row.depth == 0 { root += 1 }
                    let name = live.url.lastPathComponent
                    guard root == row.root, !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                        !name.utf8.contains(0)
                    else { throw CopyIssue("来源位置异常") }
                    let source =
                        stack.last?.source.appending(component: name, directoryHint: .notDirectory)
                        ?? job.sources[root]
                    let target = (stack.last?.target ?? job.destination)
                        .appending(component: receipt.name, directoryHint: .notDirectory)
                    guard source.path.utf8.elementsEqual(live.url.path.utf8),
                        receipt.parent.mounted(on: current.target.root.device)
                            == (stack.last?.targetID ?? current.target.root)
                    else { throw CopyIssue("来源或目标超出原清单") }
                    let pair = Pair(
                        item: row, source: source, target: target, receipt: receipt,
                        sourceID: row.stamp.id.mounted(on: current.sources[root].root.device),
                        targetID: created.mounted(on: current.target.root.device),
                        fullAttributes: job.keepXattrs != false)
                    guard pair.sourceID != pair.targetID else { throw CopyIssue("来源与目标是同一文件") }
                    // Preflight the whole batch before changing any source, then
                    // recheck at each deletion if the provider exposes sync state.
                    if current.target.cloud == .iCloud || endpoints.target.cloud == .iCloud {
                        try cloudState(target).checkMoveTarget(target.lastPathComponent)
                    }
                    if current.sources[root].cloud == .iCloud || endpoints.sources[root].cloud == .iCloud {
                        try cloudState(source).checkMoveSource(source.lastPathComponent)
                    }
                    if row.folder {
                        try checkDirectory(pair, unmodified: true)
                        stack.append(pair)
                    } else {
                        files += 1
                        if removing {
                            try erase(pair, db: db)
                            result.removedSources = files
                            if files == 1 { report("已清理 1 个来源文件") }
                        } else {
                            try verify(pair, db: db, mode: job.verificationMode)
                        }
                    }
                    cursor = row.id
                    if last.duration(to: .now) > .milliseconds(200) {
                        report((removing ? "清理来源" : "复核两端") + " · \(cursor) / \(plan.entries)")
                        last = .now
                    }
                }
            }
            while let folder = stack.popLast() { try finishDirectory(folder) }
            guard root + 1 == job.sources.count, files == plan.files else { throw CopyIssue("清单数量不符") }
        }
        report("正在逐项复核来源和目标…")
        try walk(removing: false)
        try Task.checkCancellation()
        guard current.matches(try Locations.read(job)) else { throw CopyIssue("复核时设备发生变化") }
        // A crash from here on must never cause an automatic second removal.
        try persist(.interrupted)
        do {
            report("正在清理已核对的来源…")
            try walk(removing: true)
            try persist(.moved)
        } catch {
            try? persist(.interrupted)
            throw error
        }
        try? db.compact()
        return result
    }

    private static func checkDirectory(_ pair: Pair, unmodified: Bool) throws {
        let src = try Disk.directory(pair.source)
        defer { close(src) }
        let dst = try Disk.directory(pair.target)
        defer { close(dst) }
        let s = try Disk.info(src)
        guard FileID(s) == pair.sourceID, try FileID(Disk.info(dst)) == pair.targetID,
            !unmodified || Fingerprint(s) == pair.item.stamp.mounted(on: pair.sourceID.device)
        else { throw CopyIssue("目录已变化 · " + pair.source.path) }
        try Metadata.verifyImportantAttributes(from: src, to: dst, full: pair.fullAttributes)
    }

    private static func verify(_ pair: Pair, db: Journal, mode: Verification) throws {
        guard let record = try db.priorResult(pair.item.id), record.status == mode.status,
            (record.verification ?? .strict) == mode, record.size == pair.item.bytes,
            record.target == pair.target.path, record.source == pair.source.path
        else { throw CopyIssue("找不到对应的校验记录") }
        try withFiles(pair) { src, dst, check in
            guard check.source.size == check.target.size, check.source.size == pair.item.bytes else {
                throw CopyIssue("目标文件大小已改变")
            }
            if !mode.readsContent {
                try db.put("checked/" + pair.item.key, check)
                return
            }
            guard let digest = record.sha256, digest == pair.receipt.sha256 else {
                throw CopyIssue("缺少一致的内容校验记录")
            }
            var offset: Int64 = 0
            var hash = SHA256()
            while offset < pair.item.bytes {
                try Task.checkCancellation()
                let size = Int(min(Int64(CopyWorker.blockSize), pair.item.bytes - offset))
                let data = try Disk.read(dst, at: offset, count: size)
                if mode == .strict, try data != Disk.read(src, at: offset, count: size) {
                    throw CopyIssue("两端内容不同 · " + pair.source.path)
                }
                hash.update(data: data)
                offset += Int64(size)
            }
            guard FileChecksum.hex(Data(hash.finalize())) == digest,
                try Check(Disk.info(src), Disk.info(dst)) == check
            else { throw CopyIssue("内容已改变 · " + pair.source.path) }
            try db.put("checked/" + pair.item.key, check)
        }
    }

    private static func withFiles(_ pair: Pair, body: (Int32, Int32, Check) throws -> Void) throws {
        let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK
        let src = open(pair.source.path, flags)
        try Disk.check(src)
        defer { close(src) }
        let dst = open(pair.target.path, flags)
        try Disk.check(dst)
        defer { close(dst) }
        let s = try Disk.info(src)
        let t = try Disk.info(dst)
        guard s.st_mode & S_IFMT == S_IFREG, t.st_mode & S_IFMT == S_IFREG,
            s.st_nlink == 1, t.st_nlink == 1,
            Fingerprint(s) == pair.item.stamp.mounted(on: pair.sourceID.device),
            Fingerprint(t) == pair.receipt.published?.mounted(on: pair.targetID.device),
            FileID(t) == pair.targetID
        else { throw CopyIssue("文件状态或链接数量已变化 · " + pair.source.path) }
        try Metadata.verifyImportantAttributes(from: src, to: dst, full: pair.fullAttributes)
        try body(src, dst, Check(s, t))
    }

    private static func erase(_ pair: Pair, db: Journal) throws {
        try Task.checkCancellation()
        let parent = try Disk.directory(pair.source.deletingLastPathComponent())
        defer { close(parent) }
        let name = pair.source.lastPathComponent
        if pair.item.folder {
            try checkDirectory(pair, unmodified: false)
            guard let s = try Disk.at(parent, name), FileID(s) == pair.sourceID else { throw CopyIssue("目录已被替换") }
            try Disk.check(unlinkat(parent, name, AT_REMOVEDIR))
        } else {
            guard let before: Check = try db.get("checked/" + pair.item.key) else { throw CopyIssue("缺少复核记录") }
            try withFiles(pair) { _, _, live in
                guard live == before, let s = try Disk.at(parent, name), s.st_nlink == 1,
                    try Check(s, Disk.info(pair.target)) == before
                else { throw CopyIssue("文件在复核后发生变化 · " + pair.source.path) }
                try Task.checkCancellation()
                try Disk.check(unlinkat(parent, name, 0))
            }
        }
        if pair.item.folder {
            try db.put("removed/" + pair.item.key, [pair.item.id])
        } else if let prior = try db.priorResult(pair.item.id) {
            try db.record(
                ResultRow(
                    id: prior.id, source: prior.source, target: prior.target, size: prior.size,
                    status: prior.status, message: prior.message + " · 已移除来源", sha256: prior.sha256,
                    action: prior.action, verification: prior.verification, completedAt: prior.completedAt,
                    reusedBytes: prior.reusedBytes, sourceRemoved: true))
        }
    }
}
