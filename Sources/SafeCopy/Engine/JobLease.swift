import Foundation

/// Prevent two processes from resuming/cleaning a job at the same time.
/// A kernel lock expires even on SIGKILL.
final class JobLease {
    private let fd: Int32

    init(_ job: Transfer, storage: URL) throws {
        try FileManager.default.createDirectory(
            at: storage, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let file = job.url(in: storage, suffix: ".lock")
        let handle = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        try Disk.check(handle)
        guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
            close(handle)
            throw CopyIssue("该任务正在另一个进程中使用，请稍后再试。")
        }
        fd = handle
    }

    deinit { close(fd) }
}
