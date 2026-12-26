import Foundation
import CryptoKit

extension CopyWorker {
    static let blockSize = 8 * 1024 * 1024

    func copy(_ url: URL, dir: Int32, entry: inout Receipt, key: String, options: Transfer) throws {
        let src = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        try Disk.check(src)
        let source = FileHandle(fileDescriptor: src, closeOnDealloc: false)
        defer { close(src) }
        guard try Fingerprint(Disk.info(src)) == entry.source else { throw CopyIssue("来源已变化") }
        if let final = try Disk.at(dir, entry.name) {
            guard entry.created == FileID(final), entry.published == Fingerprint(final) else {
                throw CopyIssue("目标已存在或已被更改，未覆盖")
            }
            progress.reused += entry.source.size
            progress.verified += entry.source.size
            return
        }
        let fresh = entry.created == nil
        let flags = O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | (fresh ? O_CREAT | O_EXCL : 0)
        let fd = openat(dir, entry.temporary, flags, 0o600)
        try Disk.check(fd)
        let target = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        defer { close(fd) }
        let initial = try Disk.info(fd)
        guard initial.st_mode & S_IFMT == S_IFREG, initial.st_nlink == 1,
              initial.st_size <= entry.source.size else { throw CopyIssue("临时文件异常") }
        if fresh {
            entry.created = FileID(initial)
            try journal.put(key, entry)
        } else if entry.created != FileID(initial) {
            throw CopyIssue("临时文件已被替换，已停止写入")
        }

        var offset: Int64 = 0
        let size = entry.source.size
        while offset < size {
            try Task.checkCancellation()
            let length = Int(min(Int64(Self.blockSize), size - offset))
            let blockKey = entry.temporary + "/" + String(offset)
            var reuse = false
            if !fresh, initial.st_size >= offset + Int64(length), let expected: Data = try journal.get(blockKey) {
                progress.stage = "检查断点"
                try target.seek(toOffset: UInt64(offset))
                reuse = try digest(target, length) == expected
            }
            if reuse {
                progress.reused += Int64(length)
            } else {
                progress.stage = "正在复制"
                try source.seek(toOffset: UInt64(offset))
                let bytes = try Disk.read(source, bytes: length)
                try target.seek(toOffset: UInt64(offset))
                try target.write(contentsOf: bytes)
                try journal.put(blockKey, Data(SHA256.hash(data: bytes)))
                progress.written += Int64(length)
            }
            offset += Int64(length)
            send(force: offset == Int64(Self.blockSize))
        }

        try Task.checkCancellation()
        try Disk.check(fcopyfile(src, fd, nil, copyfile_flags_t(COPYFILE_XATTR)))
        if options.keepDate {
            var times = [initial.st_atimespec, try Disk.info(src).st_mtimespec]
            try Disk.check(futimens(fd, &times))
        }
        try target.synchronize()
        progress.stage = options.strict ? "严格校验" : "回读校验"
        if size >= Int64(Self.blockSize) { send(force: true) }
        try target.seek(toOffset: 0)
        if options.strict { try source.seek(toOffset: 0) }
        offset = 0
        while offset < size {
            try Task.checkCancellation()
            let length = Int(min(Int64(Self.blockSize), size - offset))
            guard let expected: Data = try journal.get(entry.temporary + "/" + String(offset)),
                  try digest(target, length) == expected else { throw CopyIssue("目标校验失败，请重试") }
            if options.strict, try digest(source, length) != expected { throw CopyIssue("严格校验发现来源变化") }
            offset += Int64(length)
            progress.verified += Int64(length)
            send()
        }
        try Task.checkCancellation()
        guard try Fingerprint(Disk.info(src)) == entry.source,
              try Fingerprint(Disk.info(url)) == entry.source else { throw CopyIssue("传输时来源发生变化") }
        let final = try Disk.info(fd)
        guard final.st_size == size, final.st_nlink == 1,
              let staged = try Disk.at(dir, entry.temporary), Fingerprint(staged) == Fingerprint(final) else {
            throw CopyIssue("临时文件在提交前发生变化")
        }
        // Record the verified identity before renaming, covering a crash between rename and task completion.
        entry.published = Fingerprint(final)
        try journal.put(key, entry)
        try Task.checkCancellation()
        try Disk.check(renameatx_np(dir, entry.temporary, dir, entry.name, UInt32(RENAME_EXCL)))
    }

    private func digest(_ handle: FileHandle, _ length: Int) throws -> Data {
        Data(SHA256.hash(data: try Disk.read(handle, bytes: length)))
    }
}
