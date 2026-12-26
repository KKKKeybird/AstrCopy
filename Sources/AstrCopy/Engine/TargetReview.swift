import CryptoKit
import Foundation

/// Compare the completed task's recorded hashes to the destination as it is
/// now. This operation never opens a source, rewrites a file or alters the
/// original copy report.
enum TargetReview {
    struct Problem: Identifiable, Sendable {
        let id: Int64
        let path: String
        let reason: String
    }

    struct Progress: Sendable {
        var current = ""
        var total = 0
        var count = 0
        var passed = 0
        var read: Int64 = 0
        var bytes: Int64 = 0
        var problems: [Problem] = []
        var failed: Int { count - passed }
        var fraction: Double {
            guard total > 0 else { return 0 }
            if count == total { return 1 }
            if bytes == 0 { return Double(count) / Double(total) }
            return min(0.999, Double(read) / Double(bytes))
        }
    }

    @concurrent
    static func run(
        _ job: Transfer, storage: URL,
        report: @MainActor @Sendable (Progress) -> Void = { _ in }
    ) async throws -> Progress {
        try Task.checkCancellation()
        let data = try Data(contentsOf: job.url(in: storage, suffix: ".done"))
        let receipt = try JSONDecoder().decode(FinishedTransfer.self, from: data)
        guard receipt.job.verificationMode.readsContent else { throw CopyIssue("本任务未生成 SHA-256 校验清单") }
        let root = try Disk.canonical(job.destination)
        guard receipt.id == job.id, receipt.job.destination.path.utf8.elementsEqual(root.path.utf8),
            let endpoint = receipt.job.locations?.target, receipt.result.complete > 0
        else { throw CopyIssue("没有可用的已完成记录。") }
        let live = try Endpoint.read(root)
        guard endpoint.matches(live, readOnly: true) else {
            throw CopyIssue("目标文件夹与历史记录不符，请检查原设备是否已挂载。")
        }
        let dir = try Disk.directory(root)
        defer { close(dir) }
        guard try FileID(Disk.info(dir)) == live.root else { throw CopyIssue("目标目录已改变。") }
        let db = try Journal(job.url(in: storage, suffix: ".sqlite"), readOnly: true)
        try db.exec("BEGIN")
        defer { try? db.exec("ROLLBACK") }
        var state = Progress(
            total: receipt.result.complete, bytes: receipt.result.total - receipt.result.skippedBytes)
        await report(state)
        var cursor: Int64 = 0
        var declared: Int64 = 0
        var last = ContinuousClock.now
        while true {
            let rows = try db.results(status: .copied, after: cursor)
            if rows.isEmpty { break }
            for row in rows {
                try Task.checkCancellation()
                let path = try row.relativeTarget(under: root.path)
                guard row.id > cursor, row.size >= 0, row.size <= state.bytes - declared,
                    let expected = row.sha256, expected.count == 64, expected.allSatisfy(\.isHexDigit)
                else { throw CopyIssue("任务缺少完整的 SHA-256 记录，无法确认结果。") }
                cursor = row.id
                declared += row.size
                state.current = path
                do {
                    let fd = openat(dir, path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
                    try Disk.check(fd)
                    defer { close(fd) }
                    let info = try Disk.info(fd)
                    guard info.st_mode & S_IFMT == S_IFREG, info.st_dev == live.root.device else {
                        throw CopyIssue("目标不再是该卷上的普通文件")
                    }
                    guard info.st_size == row.size else { throw CopyIssue("文件长度已变化") }
                    var hash = SHA256()
                    var offset: Int64 = 0
                    while offset < row.size {
                        try Task.checkCancellation()
                        let length = min(row.size - offset, Int64(CopyWorker.blockSize))
                        let bytes = try Disk.read(fd, at: offset, count: Int(length))
                        hash.update(data: bytes)
                        offset += length
                        state.read += length
                        if last.duration(to: .now) >= .milliseconds(160) {
                            await report(state)
                            last = .now
                        }
                    }
                    guard try Fingerprint(Disk.info(fd)) == Fingerprint(info),
                        let final = try Disk.at(dir, path), Fingerprint(final) == Fingerprint(info)
                    else { throw CopyIssue("文件在复查时被替换或修改") }
                    guard FileChecksum.hex(Data(hash.finalize())) == expected else {
                        throw CopyIssue("SHA-256 与复制时的记录不一致")
                    }
                    state.passed += 1
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if TransferFailure.connection(error) { throw error }
                    if state.problems.count < 100 {
                        let reason = TransferFailure.posix(error) == .ENOENT ? "找不到文件" : error.localizedDescription
                        state.problems.append(Problem(id: row.id, path: path, reason: reason))
                    }
                }
                state.count += 1
                if last.duration(to: .now) >= .milliseconds(160) {
                    await report(state)
                    last = .now
                }
            }
        }
        try Task.checkCancellation()
        guard state.count == state.total, declared == state.bytes else { throw CopyIssue("结果清单不完整，复查未通过。") }
        guard live.matches(try Endpoint.read(root), readOnly: true) else {
            throw CopyIssue("复查期间目标设备发生变化。")
        }
        state.current = ""
        return state
    }
}
