import Foundation

/// Hints for the UI. Provider location is independent of the underlying volume
/// identity and is never used to authorize writes or deletion.
enum CloudLocation: String, Codable, Sendable {
    case iCloud, fileProvider

    static func detect(
        _ url: URL, ubiquitous: Bool, dataless: Bool,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Self? {
        if ubiquitous { return .iCloud }
        let path = url.path
        let library = home.appending(component: "Library", directoryHint: .isDirectory).path
        func inside(_ folder: String) -> Bool {
            let root = library + "/" + folder
            return path == root || path.hasPrefix(root + "/")
        }
        if inside("Mobile Documents") { return .iCloud }
        if dataless || inside("CloudStorage") { return .fileProvider }
        return nil
    }
}

/// A provider failure pauses the queue entry. Retrying does not require a new job.
struct CloudWait: LocalizedError, Sendable {
    let reason: String
    var errorDescription: String? { reason }
}

enum CloudFiles {
    static func isPlaceholder(_ info: stat) -> Bool {
        info.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// Synchronous on purpose. A Swift task must not suspend while this thread's
    /// file policy is changed. Other jobs and the UI retain their normal policy.
    static func metadataOnly<T>(_ operation: () throws -> T) rethrows -> T {
        let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let scope = IOPOL_SCOPE_THREAD
        let saved = getiopolicy_np(type, scope)
        guard saved >= 0, setiopolicy_np(type, scope, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            return try operation()
        }
        defer { _ = setiopolicy_np(type, scope, saved) }
        return try operation()
    }

    struct State: Sendable {
        var ubiquitous = false
        var stale = false
        var notDownloaded = false
        var conflict = false
        var downloadError: String?
        var uploadError: String?
        var uploading = false
        var uploaded: Bool?

        static func read(_ url: URL) throws -> State {
            // Read fresh values on every poll, without using cached URL metadata.
            let current = URL(
                filePath: url.path, directoryHint: url.hasDirectoryPath ? .isDirectory : .notDirectory)
            let v = try current.resourceValues(forKeys: [
                .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey,
                .ubiquitousItemDownloadingErrorKey, .ubiquitousItemUploadingErrorKey, .ubiquitousItemIsUploadingKey,
                .ubiquitousItemIsUploadedKey,
            ])
            return State(
                ubiquitous: v.isUbiquitousItem == true,
                stale: v.ubiquitousItemDownloadingStatus == .downloaded,
                notDownloaded: v.ubiquitousItemDownloadingStatus == .notDownloaded,
                conflict: v.ubiquitousItemHasUnresolvedConflicts == true,
                downloadError: v.ubiquitousItemDownloadingError?.localizedDescription,
                uploadError: v.ubiquitousItemUploadingError?.localizedDescription,
                uploading: v.ubiquitousItemIsUploading == true, uploaded: v.ubiquitousItemIsUploaded)
        }

        func checkConflict(_ name: String) throws {
            if conflict { throw CloudWait(reason: "iCloud 中有未解决的版本冲突，请在 Finder 中处理后继续 · " + name) }
        }

        func checkMoveSource(_ name: String) throws {
            try checkConflict(name)
            if stale || uploading || uploadError != nil {
                throw CopyIssue("iCloud 来源仍有待同步的内容，请同步后再完成移动 · " + name)
            }
        }

        func checkMoveTarget(_ name: String) throws {
            try checkConflict(name)
            if let uploadError { throw CopyIssue("iCloud 上传失败，请检查后重试 · \(name) · \(uploadError)") }
            if uploading || uploaded == false || stale {
                throw CopyIssue("iCloud 尚未同步完成，请在 Finder 中确认上传后再完成移动 · " + name)
            }
        }
    }

    /// Ask for one item only after collision handling has selected it for copying.
    /// Other File Providers materialize on demand during ordinary filesystem I/O.
    static func prepare(
        _ url: URL, dataless: Bool, location: CloudLocation?,
        status: (String) -> Void,
        read: (URL) throws -> State = State.read,
        request: (URL) throws -> Void = { try FileManager.default.startDownloadingUbiquitousItem(at: $0) },
        wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(500)) }
    ) async throws {
        guard dataless || location == .iCloud else { return }
        try Task.checkCancellation()
        if dataless { status("等待云盘下载") }
        let name = url.lastPathComponent
        var state: State
        do { state = try read(url) } catch {
            // Third-party placeholders may not expose any iCloud keys.
            guard location == .iCloud else { return }
            throw CloudWait(reason: "无法读取 iCloud 状态，请在 Finder 中确认下载后继续 · " + name)
        }
        try state.checkConflict(name)
        guard state.ubiquitous && (state.notDownloaded || state.stale) else { return }
        status("等待 iCloud 下载")
        do { try request(url) } catch {
            throw CloudWait(reason: "无法请求 iCloud 下载，请检查网络后继续 · \(name) · \(error.localizedDescription)")
        }
        for _ in 0..<240 {
            try Task.checkCancellation()
            do { state = try read(url) } catch {
                throw CloudWait(reason: "下载期间无法读取 iCloud 状态，请稍后继续 · " + name)
            }
            try state.checkConflict(name)
            if let error = state.downloadError {
                throw CloudWait(reason: "iCloud 下载失败，请在 Finder 中下载后继续 · \(name) · \(error)")
            }
            if !state.stale && !state.notDownloaded { return }
            try await wait()
        }
        throw CloudWait(reason: "iCloud 仍在下载，任务已暂停。请在 Finder 中确认下载后继续 · " + name)
    }
}
