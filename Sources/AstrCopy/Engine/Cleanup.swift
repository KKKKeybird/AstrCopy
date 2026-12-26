import Foundation

/// Delete only private, single-link temporary files of the explicitly
/// cancelled job. Never delete directories or open a source file for writing.
enum Cleanup {
    @concurrent
    static func discard(_ job: Transfer, storage: URL, includingPartials: Bool, archive: Bool = false) async throws
    {
        let lease = try JobLease(job, storage: storage)
        defer { withExtendedLifetime(lease) {} }
        let database = job.url(in: storage, suffix: ".sqlite")
        if includingPartials, job.direct != true, FileManager.default.fileExists(atPath: database.path) {
            try removePartials(job, database: database)
        }
        if archive, FileManager.default.fileExists(atPath: database.path) {
            let db = try Journal(database)
            if let plan: Inventory = try db.get("inventory") {
                try archiveLog(job, db: db, plan: plan, storage: storage)
                try? db.compact()
                return
            }
        }
        try job.forget(in: storage)
    }

    /// Keep the final result of each attempted file and label the untouched remainder.
    private static func archiveLog(_ job: Transfer, db: Journal, plan: Inventory, storage: URL) throws {
        var info = ProgressInfo()
        info.endedEarly = true
        info.stage = "已提前结束"
        info.count = plan.files
        info.total = plan.bytes
        info.verification = job.verificationMode
        var location = PlanLocation()
        var cursor: Int64 = 0
        try db.exec("BEGIN IMMEDIATE")
        do {
            while cursor < plan.entries {
                let rows = try db.page(after: cursor)
                guard !rows.isEmpty else { throw CopyIssue("任务清单不完整") }
                for item in rows {
                    let live = try location.resolve(item, sources: job.sources)
                    cursor = item.id
                    let row: ResultRow
                    if let prior = try db.priorResult(item.id) {
                        row = prior
                    } else {
                        if item.folder { continue }
                        row = ResultRow(
                            id: item.id, source: live.url.path, target: nil, size: item.bytes, status: .skipped,
                            message: "任务提前结束，未记录完成结果", action: .ignored, verification: job.verificationMode,
                            completedAt: .now)
                        try db.record(row)
                    }
                    info.include(row)
                    switch row.status {
                    case .failed: info.failures += 1
                    case .skipped:
                        info.skipped += 1
                        info.skippedBytes += row.size
                    default:
                        info.complete += 1
                        info.reused += row.reusedBytes ?? 0
                        info.written += row.size - (row.reusedBytes ?? 0)
                        if row.status == .copied { info.verified += row.size }
                    }
                }
            }
            try db.exec("COMMIT")
        } catch {
            try? db.exec("ROLLBACK")
            throw error
        }
        try FinishedTransfer(job: job, result: info, date: .now).save(in: storage)
    }

    private static func removePartials(_ job: Transfer, database: URL) throws {
        let journal = try Journal(database, readOnly: true)
        guard let _: Inventory = try journal.get("inventory") else { return }
        let destination = try Disk.canonical(job.destination)
        let endpoint = try Endpoint.read(destination)
        guard let saved = job.locations?.target, saved.matches(endpoint) else {
            throw CopyIssue("无法确认目标磁盘，已保留临时文件和任务记录。")
        }
        var stack: [(URL, FileID)?] = [(destination, endpoint.root)]
        var cursor: Int64 = 0
        while true {
            let page = try journal.page(after: cursor)
            guard !page.isEmpty else { break }
            for item in page {
                cursor = item.id
                guard item.depth >= 0, item.depth < stack.count else { throw CopyIssue("任务清单层级异常") }
                if stack.count > item.depth + 1 { stack.removeLast(stack.count - item.depth - 1) }
                let parent = stack[item.depth]
                if item.folder { stack.append(nil) }
                guard let (url, parentID) = parent,
                    let receipt: CopyWorker.Receipt = try journal.get(item.key),
                    let created = receipt.created?.mounted(on: endpoint.root.device)
                else { continue }
                try receipt.validate()
                let dir = try Disk.directory(url)
                defer { close(dir) }
                guard try FileID(Disk.info(dir)) == parentID,
                    parentID == receipt.parent.mounted(on: endpoint.root.device)
                else {
                    throw CopyIssue("原目录已被替换，无法安全清理")
                }
                if item.folder {
                    guard let s = try Disk.at(dir, receipt.name), FileID(s) == created,
                        s.st_mode & S_IFMT == S_IFDIR
                    else {
                        throw CopyIssue("原目录已改变，已停止清理")
                    }
                    stack[item.depth + 1] = (
                        url.appending(component: receipt.name, directoryHint: .isDirectory), created
                    )
                } else if let s = try Disk.at(dir, receipt.temporary) {
                    guard s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1,
                        FileID(s) == created, FileID(s) != receipt.source.id
                    else {
                        throw CopyIssue("临时文件身份不匹配，已保留文件")
                    }
                    try Disk.check(unlinkat(dir, receipt.temporary, 0))
                }
            }
        }
    }
}
