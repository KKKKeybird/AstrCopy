import Foundation

struct PlanItem: Codable {
    let id: Int64
    let root: Int
    let depth: Int
    let url: URL
    let stamp: Fingerprint
    let folder: Bool
    let unsupported: String?

    var key: String { "item/" + String(id) }
    var bytes: Int64 { folder ? 0 : stamp.size }
}

struct Inventory: Codable {
    var entries: Int64 = 0
    var files = 0
    var bytes: Int64 = 0
}

/// Depth-first, bounded-memory enumeration. Opening every visited directory
/// with O_NOFOLLOW_ANY prevents a changed path from redirecting the walk.
enum Scan {
    static func walk(
        _ url: URL, depth: Int = 0, volume: dev_t? = nil, excluding root: FileID? = nil,
        readInfo: (URL) throws -> stat = Disk.info,
        openPlaceholderDirectory: (URL) throws -> Bool = { _ in true },
        yield: (URL, Int, stat, String?) throws -> Void
    ) throws {
        try Task.checkCancellation()
        let info = try readInfo(url)
        let folder = info.st_mode & S_IFMT == S_IFDIR
        guard FileID(info) != root else { throw CopyIssue("目标位于来源内") }
        if volume != nil, volume != info.st_dev {
            return try yield(url, depth, info, "已阻止跨入嵌套挂载点")
        }
        guard folder else {
            let kind = info.st_mode & S_IFMT
            let unsupported = kind == S_IFREG ? nil : "不支持符号链接或特殊文件"
            return try yield(url, depth, info, unsupported)
        }
        if CloudFiles.isPlaceholder(info), try !openPlaceholderDirectory(url) { return }
        if try url.resourceValues(forKeys: [.isPackageKey]).isPackage == true {
            return try yield(url, depth, info, "暂不支持文件包")
        }
        guard depth < 192 else { throw CopyIssue("目录嵌套超过 192 层，已停止扫描") }
        let fd = try Disk.directory(url)
        guard let directory = fdopendir(fd) else {
            let code = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        defer { closedir(directory) }
        guard try FileID(Disk.info(fd)) == FileID(info) else { throw CopyIssue("扫描中的目录已改变") }
        try yield(url, depth, info, nil)
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { try Disk.check(-1) }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
                String(bytes: bytes.prefix(length), encoding: .utf8)
            }
            guard let name else { throw CopyIssue("遇到无法识别的文件名，已停止扫描") }
            if name == "." || name == ".." { continue }
            try autoreleasepool {
                let child = url.appending(component: name, directoryHint: .notDirectory)
                try walk(
                    child, depth: depth + 1, volume: info.st_dev, excluding: root, readInfo: readInfo,
                    openPlaceholderDirectory: openPlaceholderDirectory, yield: yield)
            }
        }
        guard try Fingerprint(Disk.info(fd)) == Fingerprint(info) else {
            throw CopyIssue("扫描期间目录内容发生变化 · " + url.path)
        }
    }
}
