import Foundation

/// Delete only private, single-link temporary files of the explicitly
/// cancelled job. Never delete directories or open a source file for writing.
enum Cleanup {
    @concurrent
    static func discard(_ job: Transfer, storage: URL, includingPartials: Bool) async throws {
        let lease = try JobLease(job, storage: storage)
        defer { withExtendedLifetime(lease) {} }
        let database = job.url(in: storage, suffix: ".sqlite")
        if includingPartials, job.direct != true, FileManager.default.fileExists(atPath: database.path) {
            try removePartials(job, database: database)
        }
        try job.forget(in: storage)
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
