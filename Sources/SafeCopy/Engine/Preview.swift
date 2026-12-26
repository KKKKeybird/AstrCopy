import Foundation

// Metadata only. The transfer always performs its own authoritative validation.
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
                let size = try result.measure(url)
                result.sizes[url] = size
                result.total = result.total.map { $0 + size }
            } catch {
                result.total = nil
            }
        }
        return result
    }

    private mutating func measure(_ url: URL) throws -> Int64 {
        try Task.checkCancellation()
        let info = try Disk.info(url)
        if info.st_mode & S_IFMT == S_IFREG {
            count += 1
            return info.st_size
        }
        guard info.st_mode & S_IFMT == S_IFDIR,
              try url.resourceValues(forKeys: [.isPackageKey]).isPackage != true else {
            throw CopyIssue("无法统计此项目")
        }
        var size: Int64 = 0
        for entry in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            size += try measure(entry)
        }
        return size
    }

    @concurrent
    static func destination(_ url: URL) async throws -> (URL, Int64?) {
        let resolved = try Disk.canonical(url)
        guard try Disk.info(resolved).st_mode & S_IFMT == S_IFDIR,
              try resolved.resourceValues(forKeys: [.isPackageKey]).isPackage != true else {
            throw CopyIssue("请选择普通文件夹，原选择已保留。")
        }
        guard access(resolved.path, W_OK | X_OK) == 0 else {
            throw CopyIssue("此文件夹不可写，请检查权限或重新选择。")
        }
        let capacity = try? resolved.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        return (resolved, capacity.map(Int64.init))
    }
}
