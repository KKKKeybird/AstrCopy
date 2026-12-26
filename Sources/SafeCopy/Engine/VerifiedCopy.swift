import Foundation
import CryptoKit

extension CopyWorker {
    static let blockSize = 8 * 1024 * 1024

    func copy(_ url: URL, dir: Int32, entry: inout Receipt, key: String,
              options: Transfer, expected: Fingerprint) throws {
        let src = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        try Disk.check(src)
        defer { close(src) }
        guard try Fingerprint(Disk.info(src)) == expected else { throw CopyIssue("来源已变化") }
        let direct = options.direct == true
        if let final = try Disk.at(dir, entry.name), entry.published != nil || !direct || entry.created == nil {
            guard entry.created == FileID(final), entry.published == Fingerprint(final) else {
                throw CopyIssue("目标已存在或已被更改，未覆盖")
            }
            progress.reused += expected.size
            progress.verified += expected.size
            return
        }

        let fresh = entry.created == nil
        let name = direct ? entry.name : entry.temporary
        // If the volume cannot perform an exclusive rename, explicit compatible
        // mode uses exclusive creation and append-only writes. Never truncate.
        let flags = O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | (direct ? O_APPEND : 0)
        let fd = openat(dir, name, flags | (fresh ? O_CREAT | O_EXCL : 0), 0o600)
        try Disk.check(fd)
        var closed = false
        defer { if !closed { close(fd) } }
        let initial = try Disk.info(fd)
        guard initial.st_mode & S_IFMT == S_IFREG, initial.st_nlink == 1,
              initial.st_size <= expected.size, FileID(initial) != expected.id else {
            throw CopyIssue("目标文件身份、长度或链接数量异常")
        }
        if fresh {
            entry.created = FileID(initial)
            try journal.put(key, entry)
        } else if entry.created != FileID(initial) {
            throw CopyIssue("未完成的文件已被替换，已停止写入")
        }

        let source = FileHandle(fileDescriptor: src, closeOnDealloc: false)
        let target = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try writeBlocks(source, target: target, entry: &entry, initial: initial.st_size,
                        fresh: fresh, direct: direct, key: key)
        try Task.checkCancellation()
        try Metadata.apply(from: src, to: fd, keepDate: options.keepDate)
        try Disk.check(fsync(fd))
        try verifyBlocks(source, target: target, entry: entry, strict: options.strict, direct: direct)
        try Task.checkCancellation()
        guard try Fingerprint(Disk.info(src)) == expected,
              try Fingerprint(Disk.info(url)) == expected else { throw CopyIssue("传输时来源发生变化") }
        let final = try Disk.info(fd)
        guard final.st_size == expected.size, final.st_nlink == 1,
              let staged = try Disk.at(dir, name), Fingerprint(staged) == Fingerprint(final) else {
            throw CopyIssue("目标文件在提交前发生变化")
        }
        // The zero-length exFAT ID can change even on futimens. Both the
        // original descriptor and name must identify the same verified file.
        entry.created = FileID(final)
        let result = close(fd)
        closed = true
        try Disk.check(result)
        guard let checked = try Disk.at(dir, name), FileID(checked) == entry.created,
              checked.st_size == expected.size, checked.st_nlink == 1 else {
            throw CopyIssue("关闭文件时目标发生变化")
        }
        // Intent and identity are durable before the directory entry changes.
        // On recovery we accept a published name only if its fingerprint matches.
        entry.published = Fingerprint(checked)
        try journal.put(key, entry)
        if !direct {
            try Task.checkCancellation()
            try Disk.check(renameatx_np(dir, entry.temporary, dir, entry.name, UInt32(RENAME_EXCL)))
        }
        guard let output = try Disk.at(dir, entry.name), Fingerprint(output) == entry.published else {
            throw CopyIssue("提交结果不确定，请检查目标")
        }
    }

    private func writeBlocks(_ source: FileHandle, target: FileHandle, entry: inout Receipt,
                             initial: Int64, fresh: Bool, direct: Bool, key receiptKey: String) throws {
        var offset: Int64 = 0
        while offset < entry.source.size {
            try Task.checkCancellation()
            let length = min(Int64(Self.blockSize), entry.source.size - offset)
            let key = entry.temporary + "/" + String(offset)
            let available = min(length, max(0, initial - offset))
            var reuse = false
            if !fresh, available == length, let expected: Data = try journal.get(key) {
                progress.stage = "检查断点"
                try target.seek(toOffset: UInt64(offset))
                reuse = try digest(target, Int(length)) == expected
            }
            if reuse {
                progress.reused += length
            } else {
                progress.stage = "正在复制"
                try source.seek(toOffset: UInt64(offset))
                let bytes = try Disk.read(source, bytes: Int(length))
                try target.seek(toOffset: UInt64(offset))
                if direct, available > 0 {
                    // A crash can leave an unjournaled tail. Never overwrite
                    // unknown bytes in a visible file, even when its ID matches.
                    guard try Disk.read(target, bytes: Int(available)) == bytes.prefix(Int(available)) else {
                        throw CopyIssue("兼容模式的未完成文件已改变，已保留原样")
                    }
                    progress.reused += available
                    if available < length { try target.write(contentsOf: bytes.dropFirst(Int(available))) }
                    progress.written += length - available
                } else {
                    try target.write(contentsOf: bytes)
                    progress.written += length
                }
                // exFAT assigns a new file ID on the first cluster allocation.
                // Trust only the original open descriptor, never a second lookup by name.
                if initial == 0 && offset == 0 {
                    let allocated = FileID(try Disk.info(target.fileDescriptor))
                    if allocated != entry.created {
                        entry.created = allocated
                        try journal.put(receiptKey, entry)
                    }
                }
                try journal.put(key, Data(SHA256.hash(data: bytes)))
            }
            offset += length
            send(force: offset == Int64(Self.blockSize))
        }
    }

    private func verifyBlocks(_ source: FileHandle, target: FileHandle, entry: Receipt,
                              strict: Bool, direct: Bool) throws {
        progress.stage = strict ? "严格校验" : "回读校验"
        if entry.source.size >= Int64(Self.blockSize) { send(force: true) }
        try target.seek(toOffset: 0)
        var offset: Int64 = 0
        while offset < entry.source.size {
            try Task.checkCancellation()
            let length = Int(min(Int64(Self.blockSize), entry.source.size - offset))
            guard let expected: Data = try journal.get(entry.temporary + "/" + String(offset)) else {
                throw CopyIssue("缺少校验记录")
            }
            let matches = try digest(target, length) == expected
            if strict || !matches {
                try source.seek(toOffset: UInt64(offset))
                let original = try Disk.read(source, bytes: length)
                guard Data(SHA256.hash(data: original)) == expected else {
                    throw CopyIssue("校验发现来源变化，已保留源文件")
                }
                if !matches {
                    guard !direct else { throw CopyIssue("目标校验失败，兼容模式不改写已有字节") }
                    // Repair once, only in a temporary file owned by this task.
                    try target.seek(toOffset: UInt64(offset))
                    try target.write(contentsOf: original)
                    try Disk.check(fsync(target.fileDescriptor))
                    try target.seek(toOffset: UInt64(offset))
                    guard try digest(target, length) == expected else { throw CopyIssue("重传后校验仍失败") }
                    if job.keepDate {
                        var times = [try Disk.info(target.fileDescriptor).st_atimespec,
                                     try Disk.info(source.fileDescriptor).st_mtimespec]
                        try Disk.check(futimens(target.fileDescriptor, &times))
                    }
                }
            }
            offset += Int64(length)
            progress.verified += Int64(length)
            send()
        }
    }

    private func digest(_ handle: FileHandle, _ length: Int) throws -> Data {
        Data(SHA256.hash(data: try Disk.read(handle, bytes: length)))
    }
}
