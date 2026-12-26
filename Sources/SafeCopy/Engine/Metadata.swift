import Foundation

enum Metadata {
    /// Copy Finder tags, quarantine, extended attributes and resource fork.
    /// Do not reproduce privileged permission bits or foreign ownership.
    static func apply(from src: Int32, to dst: Int32, keepDate: Bool) throws {
        try Disk.check(fcopyfile(src, dst, nil, copyfile_flags_t(COPYFILE_XATTR)))
        if keepDate {
            var times = [try Disk.info(dst).st_atimespec, try Disk.info(src).st_mtimespec]
            try Disk.check(futimens(dst, &times))
        }
    }
}
