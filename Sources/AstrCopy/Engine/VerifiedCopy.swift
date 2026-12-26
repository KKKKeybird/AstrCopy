import CryptoKit
import Foundation

extension CopyWorker {
    static let blockSize = 8 * 1024 * 1024

    func copy(
        _ url: URL, dir: Int32, entry: inout Receipt, key: String,
        options: Transfer, expected: Fingerprint, itemID: Int64, dataless: Bool, cloud: CloudLocation?
    ) async throws {
        if dataless && !options.strict, let published = entry.published,
            let final = try Disk.at(dir, entry.name), Fingerprint(final) == published,
            FileID(final) == entry.created, final.st_nlink == 1, final.st_size == expected.size,
            let prior = try journal.priorResult(itemID), prior.status == options.verificationMode.status,
            !options.verificationMode.readsContent || (entry.sha256 != nil && entry.sha256 == prior.sha256)
        {
            // An evicted source need not be fetched again for an already committed item.
            progress.reused += expected.size
            if options.verificationMode.readsContent { progress.verified += expected.size }
            return
        }
        if dataless || cloud == .iCloud {
            try await CloudFiles.prepare(
                url, dataless: dataless, location: cloud,
                status: { stage in
                    progress.stage = stage
                    progress.speed = 0
                    send(force: true)
                })
            try Task.checkCancellation()
        }
        let src = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        try Disk.check(src)
        defer { close(src) }
        try Task.checkCancellation()
        guard try Fingerprint(Disk.info(src)) == expected else { throw CopyIssue("来源已变化") }
        let direct = options.direct == true
        if let final = try Disk.at(dir, entry.name),
            Fingerprint(final) != entry.replaced,
            entry.published != nil || !direct || entry.created == nil
        {
            guard entry.created == FileID(final), entry.published == Fingerprint(final) else {
                throw CopyIssue("目标已存在或已被更改，未覆盖")
            }
            try finishExchange(entry, dir: dir)
            let prior = try journal.priorResult(itemID)
            progress.reused += expected.size
            if !options.verificationMode.readsContent {
                guard final.st_size == expected.size else { throw CopyIssue("目标大小不一致") }
                entry.sha256 = nil
            } else if options.strict || prior?.status != .copied || entry.sha256 == nil {
                let fd = openat(dir, entry.name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                try Disk.check(fd)
                defer { close(fd) }
                guard try Fingerprint(Disk.info(fd)) == entry.published else { throw CopyIssue("成品已变化") }
                entry.sha256 = try verifyBlocks(src, target: fd, entry: entry, strict: options.strict, direct: true)
                guard try Fingerprint(Disk.info(fd)) == entry.published,
                    try Fingerprint(Disk.info(src)) == expected
                else { throw CopyIssue("复查时文件发生变化") }
            } else {
                progress.verified += expected.size
            }
            return
        }

        let fresh = entry.created == nil
        let name = direct ? entry.name : entry.temporary
        // If the volume cannot perform an exclusive rename, explicit compatible
        // mode uses exclusive creation and append-only writes. Never truncate.
        // A name collision can leave an already sealed, read-only staging
        // file. Recheck the receipt and blocks without making it writable.
        let sealed = !fresh && !direct && options.keepPermissions == true && entry.published != nil
        let readOnly = try sealed && (Disk.info(src).st_mode & 0o200 == 0)
        let flags = (readOnly ? O_RDONLY : O_RDWR) | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | (direct ? O_APPEND : 0)
        let fd = openat(dir, name, flags | (fresh ? O_CREAT | O_EXCL : 0), 0o600)
        try Disk.check(fd)
        var closed = false
        defer { if !closed { close(fd) } }
        let initial = try Disk.info(fd)
        guard initial.st_mode & S_IFMT == S_IFREG, initial.st_nlink == 1,
            initial.st_size <= expected.size, FileID(initial) != expected.id
        else {
            throw CopyIssue("目标文件身份、长度或链接数量异常")
        }
        if fresh {
            entry.created = FileID(initial)
            try journal.put(key, entry)
        } else if entry.created != FileID(initial) {
            throw CopyIssue("未完成的文件已被替换，已停止写入")
        }

        if readOnly {
            guard Fingerprint(initial) == entry.published, initial.st_size == expected.size,
                initial.st_mode & 0o777 == (try Disk.info(src)).st_mode & 0o777
            else { throw CopyIssue("只读暂存文件已变化，未提交") }
            try Metadata.verifyImportantAttributes(from: src, to: fd, full: options.keepXattrs != false)
        }
        try await writeBlocks(
            src, target: fd, entry: &entry, initial: initial.st_size,
            fresh: fresh, direct: direct, key: key, readOnly: readOnly)
        try Task.checkCancellation()
        if !readOnly {
            try Metadata.apply(from: src, to: fd, options: options)
            try Disk.check(fsync(fd))
        }
        if options.verificationMode.readsContent {
            entry.sha256 = try verifyBlocks(
                src, target: fd, entry: entry, strict: options.strict, direct: direct || readOnly)
        } else {
            entry.sha256 = nil
        }
        try Task.checkCancellation()
        guard try Fingerprint(Disk.info(src)) == expected,
            try Fingerprint(Disk.info(url)) == expected
        else { throw CopyIssue("传输时来源发生变化") }
        if options.keepPermissions == true && !readOnly {
            try Metadata.permissions(from: src, to: fd)
            try Disk.check(fsync(fd))
        }
        let final = try Disk.info(fd)
        guard final.st_size == expected.size, final.st_nlink == 1,
            let staged = try Disk.at(dir, name), Fingerprint(staged) == Fingerprint(final)
        else {
            throw CopyIssue("目标文件在提交前发生变化")
        }
        // The zero-length exFAT ID can change even on futimens. Both the
        // original descriptor and name must identify the same verified file.
        entry.created = FileID(final)
        let result = close(fd)
        closed = true
        try Disk.check(result)
        guard let checked = try Disk.at(dir, name), FileID(checked) == entry.created,
            checked.st_size == expected.size, checked.st_nlink == 1
        else {
            throw CopyIssue("关闭文件时目标发生变化")
        }
        // Intent and identity are durable before the directory entry changes.
        // On recovery we accept a published name only if its fingerprint matches.
        entry.published = Fingerprint(checked)
        try journal.put(key, entry)
        if !direct {
            try Task.checkCancellation()
            if let old = entry.replaced {
                guard let live = try Disk.at(dir, entry.name), Fingerprint(live) == old,
                    entry.replacedChange == [live.st_ctimespec.tv_sec, live.st_ctimespec.tv_nsec],
                    live.st_nlink == 1, live.st_mode & S_IFMT == S_IFREG
                else {
                    throw CopyIssue("原目标已变化，已中止覆盖")
                }
                try Disk.check(renameatx_np(dir, entry.temporary, dir, entry.name, UInt32(RENAME_SWAP)))
                try finishExchange(entry, dir: dir)
            } else {
                try Disk.check(renameatx_np(dir, entry.temporary, dir, entry.name, UInt32(RENAME_EXCL)))
            }
        }
        guard let output = try Disk.at(dir, entry.name), Fingerprint(output) == entry.published else {
            throw CopyIssue("提交结果不确定，请检查目标")
        }
    }

    private func writeBlocks(
        _ source: Int32, target: Int32, entry: inout Receipt,
        initial: Int64, fresh: Bool, direct: Bool, key receiptKey: String, readOnly: Bool
    ) async throws {
        var offset: Int64 = 0
        while offset < entry.source.size {
            try Task.checkCancellation()
            let length = min(Int64(Self.blockSize), entry.source.size - offset)
            let key = entry.temporary + "/" + String(offset)
            let available = min(length, max(0, initial - offset))
            var reuse = false
            if !fresh, available == length, let expected: Data = try journal.get(key) {
                progress.stage = "检查断点"
                reuse = try digest(target, at: offset, Int(length)) == expected
            }
            if reuse {
                progress.reused += length
            } else {
                guard !readOnly else { throw CopyIssue("只读暂存文件的分块不符，未提交") }
                progress.stage = "正在复制"
                try await limiter.beforeReading(bytes: length)
                let bytes = try Disk.read(source, at: offset, count: Int(length))
                if direct, available > 0 {
                    // A crash can leave an unjournaled tail. Never overwrite
                    // unknown bytes in a visible file, even when its ID matches.
                    guard try Disk.read(target, at: offset, count: Int(available)) == bytes.prefix(Int(available))
                    else {
                        throw CopyIssue("兼容模式的未完成文件已改变，已保留原样")
                    }
                    progress.reused += available
                    if available < length {
                        try Disk.write(
                            bytes.dropFirst(Int(available)), to: target, at: offset + available, append: true)
                    }
                    progress.written += length - available
                } else {
                    try Disk.write(bytes, to: target, at: offset, append: direct)
                    progress.written += length
                }
                // exFAT assigns a new file ID on the first cluster allocation.
                // Trust only the original open descriptor, never a second lookup by name.
                if initial == 0 && offset == 0 {
                    let allocated = FileID(try Disk.info(target))
                    if allocated != entry.created {
                        entry.created = allocated
                        try journal.put(receiptKey, entry)
                    }
                }
                try journal.put(key, Data(SHA256.hash(data: bytes)))
            }
            offset += length
            progress.currentBytes = offset
            send(force: offset == Int64(Self.blockSize))
        }
    }

    private func verifyBlocks(
        _ source: Int32, target: Int32, entry: Receipt,
        strict: Bool, direct: Bool
    ) throws -> String {
        var checksum = FileChecksum(size: entry.source.size)
        progress.currentBytes = 0
        progress.stage = strict ? "严格校验" : "回读校验"
        if entry.source.size >= Int64(Self.blockSize) { send(force: true) }
        var offset: Int64 = 0
        while offset < entry.source.size {
            try Task.checkCancellation()
            let length = Int(min(Int64(Self.blockSize), entry.source.size - offset))
            guard let expected: Data = try journal.get(entry.temporary + "/" + String(offset)) else {
                throw CopyIssue("缺少校验记录")
            }
            let data = try Disk.read(target, at: offset, count: length)
            let matches = Data(SHA256.hash(data: data)) == expected
            if matches { checksum.accept(data, digest: expected) }
            if strict || !matches {
                let original = try Disk.read(source, at: offset, count: length)
                guard Data(SHA256.hash(data: original)) == expected else {
                    throw CopyIssue("校验发现来源变化，已保留源文件")
                }
                if !matches {
                    guard !direct else { throw CopyIssue("目标校验失败，兼容模式不改写已有字节") }
                    // Repair once, only in a temporary file owned by this task.
                    try Disk.write(original, to: target, at: offset)
                    try Disk.check(fsync(target))
                    guard try digest(target, at: offset, length) == expected else { throw CopyIssue("重传后校验仍失败") }
                    checksum.accept(original, digest: expected)
                    if job.keepDate {
                        var times = [
                            try Disk.info(target).st_atimespec,
                            try Disk.info(source).st_mtimespec,
                        ]
                        try Disk.check(futimens(target, &times))
                    }
                }
            }
            offset += Int64(length)
            progress.currentBytes = offset
            progress.verified += Int64(length)
            send()
        }
        return checksum.finish()
    }

    private func digest(_ fd: Int32, at offset: Int64, _ length: Int) throws -> Data {
        Data(SHA256.hash(data: try Disk.read(fd, at: offset, count: length)))
    }
}
