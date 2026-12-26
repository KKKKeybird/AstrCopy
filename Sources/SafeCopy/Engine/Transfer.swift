import Foundation

struct Transfer: Codable, Sendable, Identifiable {
    enum Collision: String, CaseIterable, Codable {
        case ask = "询问"
        case keep = "保留两份"
        case skip = "跳过"
    }

    let id: UUID
    var sources: [URL]
    var destination: URL
    var collision: Collision = .ask
    var strict = false
    // Optional to keep early development journals readable. Only enabled
    // explicitly for destinations without no-replace atomic rename.
    var direct: Bool?
    var limitMiB: Int?
    var keepDate = true
    var stayAwake = true
    var closeOnSuccess = false
    var locations: Locations?
    var started: Date = .now

    static var storage: URL {
        URL.applicationSupportDirectory.appending(path: "SafeCopy/Tasks", directoryHint: .isDirectory)
    }

    func url(in root: URL, suffix: String) -> URL {
        root.appending(path: id.uuidString + suffix, directoryHint: .notDirectory)
    }

    func save(in root: URL = storage) throws {
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url(in: root, suffix: ".json"), options: .atomic)
    }

    static func pending(in root: URL = storage) -> [Transfer] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == "json" }
            .compactMap { url -> Transfer? in
                guard let data = try? Data(contentsOf: url),
                    let job = try? JSONDecoder().decode(Self.self, from: data),
                    job.id.uuidString == url.deletingPathExtension().lastPathComponent,
                    !FileManager.default.fileExists(atPath: job.url(in: root, suffix: ".done").path)
                else { return nil }
                return job
            }
            .sorted { $0.started < $1.started }
    }

    @concurrent
    func pinned() async throws -> Self {
        var copy = try Disk.validate(self)
        if try !Disk.canPublishAtomically(copy.destination), direct != true {
            throw CopyIssue("此卷不支持排他改名。请确认兼容写入选项后再开始。")
        }
        let current = try Locations.read(copy)
        if let locations {
            guard locations.matches(current) else {
                throw CopyIssue("来源或目标身份不符，已停止。请检查挂载的设备和原路径。")
            }
        } else {
            copy.locations = current
        }
        return copy
    }

    @concurrent
    func confirmedTarget(_ url: URL) async throws -> Self {
        guard let locations, locations.target.network else {
            throw CopyIssue("此任务没有需要重新确认的网络目标")
        }
        let target = try Disk.canonical(url)
        let endpoint = try Endpoint.read(target)
        guard locations.target.matches(endpoint, readOnly: true) else {
            throw CopyIssue("共享、目录编号或创建时间与原任务不符，无法继续")
        }
        var next = self
        next.destination = target
        next.locations = Locations(target: endpoint, sources: locations.sources)
        return try await next.pinned()
    }

    // Clears only local application state. Never interpret recorded file paths
    // as paths to delete, including when a disk is disconnected.
    func forget(in root: URL) throws {
        for suffix in [".json", ".done", ".sqlite", ".sqlite-wal", ".sqlite-shm", ".sqlite-journal", ".lock"] {
            let path = url(in: root, suffix: suffix).path
            if unlink(path) == -1 && errno != ENOENT { try Disk.check(-1) }
        }
    }
}

struct CopyIssue: LocalizedError, Sendable {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct ProgressInfo: Codable, Sendable {
    var stage = "正在扫描"
    var path = ""
    var currentBytes: Int64?
    var currentSize: Int64?
    var total: Int64 = 0
    var written: Int64 = 0
    var reused: Int64 = 0
    var verified: Int64 = 0
    var skippedBytes: Int64 = 0
    var count = 0
    var complete = 0
    var skipped = 0
    var failures = 0
    var messages: [String] = []
    var recent: [ResultRow] = []
    var speed = 0.0
    var remaining: Double?
    var elapsed: Double = 0
    var phaseIsVerification: Bool { stage == "回读校验" || stage == "严格校验" }
    var copyFraction: Double { ratio(for: written + reused) }
    var verifyFraction: Double { ratio(for: verified) }
    private func ratio(for bytes: Int64) -> Double {
        let expected = total - skippedBytes
        if expected == 0 { return stage == "完成" && skipped == 0 ? 1 : 0 }
        return min(1, max(0, Double(bytes) / Double(expected)))
    }

    var fraction: Double {
        if stage == "完成" { return 1 }
        guard total > 0 else { return 0 }
        return min(
            0.999, (Double(written + reused + skippedBytes) + Double(verified + skippedBytes)) / (Double(total) * 2)
        )
    }
}

struct FinishedTransfer: Codable, Identifiable {
    let job: Transfer
    let result: ProgressInfo
    let date: Date
    var id: UUID { job.id }

    static func history(in root: URL) -> [Self] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == "done" }
            .compactMap { url -> Self? in
                guard let data = try? Data(contentsOf: url),
                    let row = try? JSONDecoder().decode(Self.self, from: data),
                    row.id.uuidString == url.deletingPathExtension().lastPathComponent
                else { return nil }
                return row
            }
            .sorted { $0.date > $1.date }
    }

    func save(in root: URL) throws {
        try JSONEncoder().encode(self).write(to: job.url(in: root, suffix: ".done"), options: .atomic)
        try? FileManager.default.removeItem(at: job.url(in: root, suffix: ".json"))
    }
}

struct ResultRow: Identifiable, Codable, Sendable {
    enum Status: String, CaseIterable, Codable {
        case copied = "已校验"
        case skipped = "跳过"
        case failed = "失败"
    }
    let id: Int64
    let source: String
    let target: String?
    let size: Int64
    let status: Status
    let message: String
    var sha256: String?
}
