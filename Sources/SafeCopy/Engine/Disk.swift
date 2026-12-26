import Darwin
import Foundation

struct FileID: Codable, Hashable {
    var device: dev_t
    let inode: ino_t
    init(_ s: stat) {
        device = s.st_dev
        inode = s.st_ino
    }
}

struct Fingerprint: Codable, Equatable {
    var id: FileID
    let size: Int64
    let seconds: Int
    let nanos: Int
    init(_ s: stat) {
        id = FileID(s)
        size = s.st_size
        seconds = s.st_mtimespec.tv_sec
        nanos = s.st_mtimespec.tv_nsec
    }
}

enum Disk {
    static func check(_ result: Int32) throws {
        if result == -1 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    static func info(_ url: URL) throws -> stat {
        var s = stat()
        try check(lstat(url.path, &s))
        return s
    }

    static func info(_ fd: Int32) throws -> stat {
        var s = stat()
        try check(fstat(fd, &s))
        return s
    }

    static func at(_ dir: Int32, _ name: String) throws -> stat? {
        var s = stat()
        if fstatat(dir, name, &s, AT_SYMLINK_NOFOLLOW) == -1 {
            if errno == ENOENT { return nil }
            try check(-1)
        }
        return s
    }

    static func directory(_ url: URL) throws -> Int32 {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        try check(fd)
        return fd
    }

    /// Positional reads avoid retaining autoreleased NSData for an entire
    /// large file and keep the read/write cursors independent on resume.
    static func read(_ fd: Int32, at offset: Int64, count: Int) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var total = 0
            while total < count {
                try Task.checkCancellation()
                let n = pread(fd, base.advanced(by: total), count - total, offset + Int64(total))
                if n < 0 && errno == EINTR { continue }
                if n < 0 { try check(-1) }
                guard n > 0 else { throw CopyIssue("读取长度不足，文件可能已改变") }
                total += n
            }
        }
        return data
    }

    static func write(_ data: Data, to fd: Int32, at offset: Int64, append: Bool = false) throws {
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var total = 0
            while total < bytes.count {
                try Task.checkCancellation()
                let pointer = base.advanced(by: total)
                let count = bytes.count - total
                let n =
                    append ? Darwin.write(fd, pointer, count) : pwrite(fd, pointer, count, offset + Int64(total))
                if n < 0 && errno == EINTR { continue }
                if n < 0 { try check(-1) }
                guard n > 0 else { throw POSIXError(.EIO) }
                total += n
            }
        }
    }

    static func canonical(_ url: URL) throws -> URL {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
            url.path.hasPrefix("/"), !url.path.utf8.contains(0),
            try info(url).st_mode & S_IFMT != S_IFLNK
        else {
            throw CopyIssue("暂不支持符号链接或远程 URL")
        }
        // Foundation may abbreviate /private/var back to /var. Use the
        // kernel path so O_NOFOLLOW_ANY sees no intermediate symlink.
        guard let resolved = realpath(url.path, nil) else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { free(resolved) }
        let canonical = URL(filePath: String(cString: resolved))
        guard try FileID(info(canonical)) == FileID(info(url)) else {
            throw CopyIssue("选择的路径已变化，请重新选择")
        }
        return canonical
    }

    static func canPublishAtomically(_ url: URL) throws -> Bool {
        try url.resourceValues(forKeys: [.volumeSupportsExclusiveRenamingKey]).volumeSupportsExclusiveRenaming
            == true
    }

    static func validate(_ job: Transfer) throws -> Transfer {
        guard !job.sources.isEmpty else { throw CopyIssue("请选择来源") }
        var result = job
        result.destination = try canonical(job.destination)
        let fd = try directory(result.destination)
        defer { close(fd) }
        result.sources = try job.sources.map(canonical)
        let target = FileID(try info(fd))
        let values = try result.destination.resourceValues(forKeys: [.isPackageKey, .isWritableKey])
        guard values.isPackage != true, values.isWritable != false else {
            throw CopyIssue("目标不可写或是文件包，请另选文件夹")
        }
        var roots = Set<FileID>()
        for source in result.sources {
            try Task.checkCancellation()
            let info = try info(source)
            if job.move == true {
                let parent = try Self.info(source.deletingLastPathComponent())
                guard parent.st_dev == info.st_dev,
                    source.path != FileManager.default.homeDirectoryForCurrentUser.path
                else {
                    throw CopyIssue("不能移动整个挂载卷或用户主目录，请选择其中的项目。")
                }
            }
            guard source.path != "/" else { throw CopyIssue("不能复制系统根目录") }
            if info.st_mode & S_IFMT == S_IFDIR { roots.insert(FileID(info)) }
            if try FileID(Self.info(source.deletingLastPathComponent())) == target {
                throw CopyIssue("目标与来源所在文件夹相同")
            }
        }
        var parent = result.destination
        while true {
            if try roots.contains(FileID(info(parent))) { throw CopyIssue("不能复制到自身或子目录") }
            if parent.path == "/" { break }
            parent.deleteLastPathComponent()
        }
        return result
    }
}
