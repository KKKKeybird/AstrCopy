import Foundation

@testable import AstrCopy

final class Fixture: Sendable {
    let root: URL
    let source: URL
    let target: URL
    let store: URL
    var manager: FileManager { .default }

    init() throws {
        root = URL.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: "safecopy-test-" + UUID().uuidString)
        source = root.appending(path: "相机")
        target = root.appending(path: "备份")
        store = root.appending(path: "内部")
        try manager.createDirectory(at: source, withIntermediateDirectories: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
    }

    func file(_ name: String = "影像.raw", _ bytes: Int = 5) throws -> URL {
        let url = source.appending(path: name)
        try Data(repeating: 35, count: bytes).write(to: url)
        return url
    }

    func job(_ items: [URL]) -> Transfer {
        Transfer(id: UUID(), sources: items, destination: target, stayAwake: false)
    }

    var files: [URL] {
        get throws { try manager.contentsOfDirectory(at: target, includingPropertiesForKeys: nil) }
    }

    func interrupt(_ job: Transfer) async throws {
        let result = Task {
            try await CopyWorker.run(
                job, storage: store,
                report: { info in
                    if info.written >= CopyWorker.blockSize {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                })
        }
        do {
            _ = try await result.value
            throw CopyIssue("未触发中断")
        } catch is CancellationError {}
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}
