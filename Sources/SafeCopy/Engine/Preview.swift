import Foundation

/// Metadata only. The transfer always performs its own validation.
struct Preview: Sendable {
    var sizes: [URL: Int64] = [:]
    var total: Int64? = 0
    var count = 0

    @concurrent
    static func read(_ urls: [URL]) async -> Self {
        var result = Self()
        for url in urls {
            if Task.isCancelled { break }
            do {
                var size: Int64 = 0
                let root = try Disk.canonical(url)
                guard root.path != "/" else { throw CopyIssue("不能复制系统根目录") }
                try Scan.walk(root) { _, _, info, unsupported in
                    if unsupported != nil { result.total = nil }
                    if info.st_mode & S_IFMT == S_IFREG {
                        result.count += 1
                        size += info.st_size
                    }
                }
                result.sizes[url] = size
                result.total = result.total.map { $0 + size }
            } catch {
                result.total = nil
            }
        }
        return result
    }

    @concurrent
    static func destination(_ url: URL) async throws -> (URL, Int64?, Bool, Endpoint) {
        let resolved = try Disk.canonical(url)
        guard try Disk.info(resolved).st_mode & S_IFMT == S_IFDIR,
            try resolved.resourceValues(forKeys: [.isPackageKey]).isPackage != true
        else {
            throw CopyIssue("请选择普通文件夹，原选择已保留。")
        }
        guard access(resolved.path, W_OK | X_OK) == 0 else {
            throw CopyIssue("此文件夹不可写，请检查权限或重新选择。")
        }
        let capacity = try? resolved.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        return (
            resolved, capacity.map(Int64.init), try Disk.canPublishAtomically(resolved), try Endpoint.read(resolved)
        )
    }
}
