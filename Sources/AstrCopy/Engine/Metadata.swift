import Foundation

enum Metadata {
    private static let resourceFork = "com.apple.ResourceFork"
    private static let protectedAttributes: Set<String> = [
        resourceFork, "com.apple.metadata:_kMDItemUserTags", "com.apple.quarantine",
    ]

    /// Never copy privileged permission bits, ACLs or foreign ownership.
    /// fcopyfile accepts files and directories without following a URL again.
    static func apply(from src: Int32, to dst: Int32, options: Transfer) throws {
        let full = options.keepXattrs != false
        if full {
            try Disk.check(fcopyfile(src, dst, nil, copyfile_flags_t(COPYFILE_XATTR)))
        } else {
            // Resource forks can contain file data. Keep quarantine even when skipping optional metadata.
            guard let state = copyfile_state_alloc() else { throw CopyIssue("无法初始化属性复制") }
            defer { copyfile_state_free(state) }
            let filter: copyfile_callback_t = { what, stage, state, _, _, _ in
                if stage == COPYFILE_ERR { return COPYFILE_QUIT }
                guard what == COPYFILE_COPY_XATTR, stage == COPYFILE_START else { return COPYFILE_CONTINUE }
                var key: UnsafePointer<CChar>?
                guard copyfile_state_get(state, UInt32(COPYFILE_STATE_XATTRNAME), &key) == 0, let key else {
                    return COPYFILE_QUIT
                }
                let name = String(cString: key)
                return name == "com.apple.ResourceFork" || name == "com.apple.quarantine"
                    ? COPYFILE_CONTINUE : COPYFILE_SKIP
            }
            try Disk.check(
                copyfile_state_set(
                    state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(filter, to: UnsafeRawPointer.self)))
            try Disk.check(fcopyfile(src, dst, state, copyfile_flags_t(COPYFILE_XATTR)))
        }
        try verifyImportantAttributes(from: src, to: dst, full: full)
        if options.keepDate {
            var times = [try Disk.info(dst).st_atimespec, try Disk.info(src).st_mtimespec]
            try Disk.check(futimens(dst, &times))
        }
    }

    static func permissions(from src: Int32, to dst: Int32) throws {
        let mode = try Disk.info(src).st_mode & 0o777
        try Disk.check(fchmod(dst, mode))
        guard try Disk.info(dst).st_mode & 0o777 == mode else { throw CopyIssue("目标无法保留 POSIX 权限") }
    }

    static func verifyImportantAttributes(from src: Int32, to dst: Int32, full: Bool = true) throws {
        // One list request rather than one network round trip for each absent key.
        let size = flistxattr(src, nil, 0, 0)
        if size < 0 {
            if errno == ENOTSUP { return }
            try Disk.check(-1)
        }
        guard size > 0 else { return }
        guard size <= 1024 * 1024 else { throw CopyIssue("扩展属性名称过多，已停止提交") }
        var names = [CChar](repeating: 0, count: size)
        let actual = flistxattr(src, &names, size, 0)
        guard actual == size else { throw CopyIssue("读取扩展属性时来源发生变化") }
        for bytes in names.split(separator: 0) {
            let name = String(decoding: bytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !full && name == "com.apple.metadata:_kMDItemUserTags" { continue }
            guard protectedAttributes.contains(name) else { continue }
            let length = fgetxattr(src, name, nil, 0, 0, 0)
            guard length >= 0, fgetxattr(dst, name, nil, 0, 0, 0) == length else {
                throw CopyIssue("目标未能完整保留扩展属性 · " + name)
            }
            guard length <= Int(UInt32.max), name == resourceFork || length <= 1024 * 1024 else {
                throw CopyIssue("无法安全检查过大的扩展属性 · " + name)
            }
            var offset = 0
            while offset < length {
                try Task.checkCancellation()
                let count = min(1024 * 1024, length - offset)
                var a = Data(count: count)
                var b = Data(count: count)
                let read = a.withUnsafeMutableBytes {
                    fgetxattr(src, name, $0.baseAddress, count, UInt32(offset), 0)
                }
                let copied = b.withUnsafeMutableBytes {
                    fgetxattr(dst, name, $0.baseAddress, count, UInt32(offset), 0)
                }
                guard read == count, copied == count, a == b else { throw CopyIssue("扩展属性校验失败 · " + name) }
                offset += count
            }
        }
    }
}
