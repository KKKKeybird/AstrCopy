import Foundation

struct Transfer: Codable, Sendable, Identifiable {
    enum Collision: String, CaseIterable, Codable {
        case ask = "询问", keep = "保留两份", skip = "跳过"
    }

    let id: UUID
    var sources: [URL]
    var destination: URL
    var collision: Collision = .ask
    var strict = false
    var keepDate = true
    var stayAwake = true
    var closeOnSuccess = false

    static var storage: URL {
        URL.applicationSupportDirectory.appending(path: "SafeCopy/Tasks", directoryHint: .isDirectory)
    }

    func save(in root: URL = storage) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let url = root.appending(path: id.uuidString + ".json")
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    static func pending(in root: URL = storage) -> [Transfer] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == "json" }.compactMap {
            guard let data = try? Data(contentsOf: $0),
                  let job = try? JSONDecoder().decode(Self.self, from: data),
                  job.id.uuidString == $0.deletingPathExtension().lastPathComponent else { return nil }
            return job
        }
    }
}

struct CopyIssue: LocalizedError, Sendable {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct ProgressInfo: Sendable {
    var stage = "正在扫描"
    var path = ""
    var total: Int64 = 0
    var written: Int64 = 0
    var reused: Int64 = 0
    var verified: Int64 = 0
    var count = 0
    var complete = 0
    var skipped = 0
    var failures = 0
    var messages: [String] = []
    var speed = 0.0
    var fraction: Double {
        if stage == "完成" { return 1 }
        guard total > 0 else { return 0 }
        return min(0.999, Double(written + reused + verified) / (Double(total) * 2))
    }
}
