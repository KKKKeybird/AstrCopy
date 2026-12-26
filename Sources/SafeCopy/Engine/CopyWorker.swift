import Foundation
import CryptoKit

// A worker and its database are confined to one background task.
final class CopyWorker {
    typealias Report = @Sendable (ProgressInfo) -> Void
    typealias Ask = @Sendable (String) async -> Transfer.Collision

    struct Receipt: Codable {
        let source: Fingerprint
        let parent: FileID
        let name: String
        let temporary: String
        var created: FileID?
        var published: Fingerprint?
    }

    private let job: Transfer
    let journal: Journal
    private let ask: Ask
    private let report: Report
    private var last = Date.distantPast
    private var baseline: Int64 = 0
    var progress = ProgressInfo()
    private var destinationRoot: FileID?

    private init(job: Transfer, journal: Journal, ask: @escaping Ask, report: @escaping Report) {
        self.job = job
        self.journal = journal
        self.ask = ask
        self.report = report
    }

    @concurrent
    static func run(_ request: Transfer, storage: URL = Transfer.storage,
                    ask: @escaping Ask = { _ in .skip },
                    report: @escaping Report = { _ in }) async throws -> ProgressInfo {
        let job = try Disk.validate(request)
        try job.save(in: storage)
        let database = storage.appending(path: job.id.uuidString + ".sqlite")
        let worker = CopyWorker(job: job, journal: try Journal(database), ask: ask, report: report)
        let activity = job.stayAwake ? ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated], reason: "SafeCopy 文件传输") : nil
        defer { if let activity { ProcessInfo.processInfo.endActivity(activity) } }
        let result = try await worker.execute()
        if result.failures == 0 {
            try FileManager.default.removeItem(at: storage.appending(path: job.id.uuidString + ".json"))
            try? FileManager.default.removeItem(at: database)
        }
        return result
    }

    private func execute() async throws -> ProgressInfo {
        let root = FileID(try Disk.info(job.destination))
        if let previous: FileID = try journal.get("root"), previous != root {
            throw CopyIssue("目标目录身份已变化，请确认挂载位置后重试")
        }
        try journal.put("root", root)
        destinationRoot = root
        for url in job.sources { try scan(url) }
        send(force: true)
        for (index, url) in job.sources.enumerated() {
            try await visit(url, in: job.destination, parentID: root, prefix: String(index))
        }
        try Task.checkCancellation()
        progress.stage = progress.failures > 0 ? "部分失败" : "完成"
        progress.speed = 0
        send(force: true)
        return progress
    }

    func send(force: Bool = false) {
        let now = Date.now
        let seconds = now.timeIntervalSince(last)
        guard force || seconds >= 0.15 else { return }
        if seconds >= 0.15 {
            progress.speed = Double(progress.written - baseline) / seconds
            baseline = progress.written
            last = now
        }
        report(progress)
    }

    // Enumerate one directory at a time. Never follow a link into another tree.
    private func children(_ url: URL) throws -> [URL] {
        if try url.resourceValues(forKeys: [.isPackageKey]).isPackage == true {
            throw CopyIssue("暂不复制文件包，请单独处理 · " + url.lastPathComponent)
        }
        return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
    }

    private func scan(_ url: URL) throws {
        try Task.checkCancellation()
        let s = try Disk.info(url)
        if s.st_mode & S_IFMT == S_IFDIR {
            guard FileID(s) != destinationRoot else { throw CopyIssue("目标位于来源内") }
            for child in try children(url) { try scan(child) }
        } else {
            progress.count += 1
            if s.st_mode & S_IFMT == S_IFREG { progress.total += s.st_size }
            send()
        }
    }

    private func visit(_ url: URL, in parent: URL, parentID: FileID, prefix: String) async throws {
        try Task.checkCancellation()
        progress.path = url.path
        do {
            let s = try Disk.info(url)
            let folder = (s.st_mode & S_IFMT) == S_IFDIR
            guard folder || (s.st_mode & S_IFMT) == S_IFREG else {
                throw CopyIssue("不支持符号链接或特殊文件")
            }
            let dir = try Disk.directory(parent)
            defer { close(dir) }
            guard try FileID(Disk.info(dir)) == parentID else { throw CopyIssue("目标目录已被替换") }
            let key = prefix + ":" + url.path
            var entry: Receipt
            if let saved: Receipt = try journal.get(key) {
                guard saved.source == Fingerprint(s), saved.parent == parentID else {
                    throw CopyIssue("来源或目标已变化，请另建任务")
                }
                entry = saved
            } else {
                guard let name = try await chooseName(url, folder: folder, dir: dir) else {
                    progress.skipped += 1
                    note("跳过 · " + url.path)
                    return
                }
                entry = Receipt(source: Fingerprint(s), parent: parentID, name: name,
                                temporary: ".safecopy-" + UUID().uuidString + ".part")
                try journal.put(key, entry)
            }
            if folder {
                guard entry.source.id != destinationRoot else { throw CopyIssue("检测到目标目录嵌套") }
                if entry.created == nil {
                    try Disk.check(mkdirat(dir, entry.name, 0o700))
                    guard let created = try Disk.at(dir, entry.name) else { throw CopyIssue("新目录不可用") }
                    entry.created = FileID(created)
                    try journal.put(key, entry)
                }
                guard let existing = try Disk.at(dir, entry.name),
                      existing.st_mode & S_IFMT == S_IFDIR, FileID(existing) == entry.created else {
                    throw CopyIssue("目标文件夹已变化")
                }
                let next = parent.appending(path: entry.name, directoryHint: .isDirectory)
                for child in try children(url) {
                    try await visit(child, in: next, parentID: FileID(existing), prefix: prefix)
                }
            } else {
                try copy(url, dir: dir, entry: &entry, key: key, options: job)
                progress.complete += 1
                send()
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let code = (error as? POSIXError)?.code,
               [.ENOSPC,.EDQUOT,.EIO,.ESTALE,.ENOTCONN,.ETIMEDOUT,.ENXIO,.ENETDOWN,.EHOSTDOWN,.ENODEV].contains(code) {
                throw error
            }
            progress.failures += 1
            note(url.path + " · " + error.localizedDescription)
        }
    }

    private func note(_ message: String) {
        if progress.messages.count < 100 { progress.messages.append(message) }
        send()
    }

    private func chooseName(_ url: URL, folder: Bool, dir: Int32) async throws -> String? {
        let name = url.lastPathComponent
        if try Disk.at(dir, name) == nil { return name }
        let choice = job.collision == .ask ? await ask(name) : job.collision
        try Task.checkCancellation()
        guard choice == .keep else { return nil }
        let ext = folder ? "" : url.pathExtension
        let base = ext.isEmpty ? name : url.deletingPathExtension().lastPathComponent
        for n in 2...10000 {
            let candidate = base + " " + String(n) + (ext.isEmpty ? "" : "." + ext)
            if try Disk.at(dir, candidate) == nil { return candidate }
        }
        throw CopyIssue("没有可用的新文件名")
    }
}
