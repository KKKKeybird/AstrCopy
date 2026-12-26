import Foundation
import Testing

@testable import AstrCopy

struct CloudTests {
    private let file = URL(filePath: "/private/tmp/synthetic-cloud-item", directoryHint: .notDirectory)

    @Test func pathHintsAreComponentBoundedAndPerItem() {
        let home = URL(filePath: "/Users/example", directoryHint: .isDirectory)
        func detect(_ path: String, _ ubiquitous: Bool = false, _ dataless: Bool = false) -> CloudLocation? {
            CloudLocation.detect(home.appending(path: path), ubiquitous: ubiquitous, dataless: dataless, home: home)
        }
        #expect(detect("Library/CloudStorage/Example/Photos") == .fileProvider)
        #expect(detect("Library/Mobile Documents/com~apple~CloudDocs/Test") == .iCloud)
        #expect(detect("Documents/CloudStorage/example") == nil)
        #expect(detect("Library/CloudStorage-local") == nil)
        #expect(detect("Documents/example", true) == .iCloud)
        #expect(detect("Other/example", false, true) == .fileProvider)
    }

    @Test func metadataPolicyIsRestoredEvenWhenThrowing() {
        let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let saved = getiopolicy_np(type, IOPOL_SCOPE_THREAD)
        #expect(throws: CopyIssue.self) {
            try CloudFiles.metadataOnly {
                #expect(getiopolicy_np(type, IOPOL_SCOPE_THREAD) == IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
                throw CopyIssue("interrupted")
            }
        }
        #expect(getiopolicy_np(type, IOPOL_SCOPE_THREAD) == saved)
    }

    @Test func previewSkipsPlaceholderDirectoryAndCountsOnlineFiles() throws {
        let fx = try Fixture()
        let remote = try fx.file("remote", 17)
        _ = try fx.file("local", 3)
        let folder = fx.source.appending(path: "deferred")
        try fx.manager.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([11]).write(to: folder.appending(path: "must-not-be-enumerated"))
        // The temporary directory can have both /tmp and /private/tmp spellings.
        let placeholders = try Set([FileID(Disk.info(folder)), FileID(Disk.info(remote))])
        let preview = Preview.inspect([fx.source]) { url in
            if url.lastPathComponent == "must-not-be-enumerated" { Issue.record("Opened a placeholder directory") }
            var st = try Disk.info(url)
            if placeholders.contains(FileID(st)) { st.st_flags |= UInt32(SF_DATALESS) }
            return st
        }
        #expect(preview.placeholders == 1 && preview.deferredDirectories == 1)
        #expect(preview.count == 2 && preview.total == nil && preview.sizes[fx.source] == nil)
        let single = Preview.inspect([remote]) { url in
            var st = try Disk.info(url)
            st.st_flags |= UInt32(SF_DATALESS)
            return st
        }
        #expect(single.total == 17 && single.placeholders == 1)
    }

    @Test func ordinaryFilesDoNotQueryCloud() async throws {
        try await CloudFiles.prepare(
            file, dataless: false, location: nil,
            status: { _ in Issue.record("unexpected cloud state") },
            read: { _ in throw CopyIssue("unexpected probe") },
            request: { _ in throw CopyIssue("unexpected download") })
    }

    @Test func thirdPartyUsesSystemRead() async throws {
        var stage = ""
        try await CloudFiles.prepare(
            file, dataless: true, location: .fileProvider,
            status: { stage = $0 }, read: { _ in .init() },
            request: { _ in throw CopyIssue("unexpected iCloud request") })
        #expect(stage == "等待云盘下载")
    }

    @Test(arguments: [true, false]) func downloadsOnlyWhenRequested(stale: Bool) async throws {
        var reads = 0
        var requests = 0
        var stage = ""
        try await CloudFiles.prepare(
            file, dataless: !stale, location: .iCloud, status: { stage = $0 },
            read: { _ in
                reads += 1
                return .init(ubiquitous: true, stale: stale && reads < 3, notDownloaded: !stale && reads < 3)
            }, request: { _ in requests += 1 }, wait: {})
        #expect(requests == 1 && reads == 3 && stage == "等待 iCloud 下载")
        try await CloudFiles.prepare(
            file, dataless: false, location: .iCloud, status: { _ in },
            read: { _ in
                .init(ubiquitous: true)
            }, request: { _ in requests += 1 })
        #expect(requests == 1)
    }

    @Test func unavailableCloudCanPauseOrCancel() async {
        await #expect(throws: CloudWait.self) {
            try await CloudFiles.prepare(
                file, dataless: true, location: .iCloud, status: { _ in },
                read: { _ in .init(ubiquitous: true, notDownloaded: true) }, request: { _ in }, wait: {})
        }
        await #expect(throws: CloudWait.self) {
            try await CloudFiles.prepare(
                file, dataless: true, location: .iCloud, status: { _ in },
                read: { _ in .init(ubiquitous: true, notDownloaded: true, downloadError: "offline") },
                request: { _ in }, wait: {})
        }
        await #expect(throws: CancellationError.self) {
            try await CloudFiles.prepare(
                file, dataless: true, location: .iCloud, status: { _ in },
                read: { _ in .init(ubiquitous: true, notDownloaded: true) }, request: { _ in },
                wait: { throw CancellationError() })
        }
    }

    @Test func doNotRemoveSourceWhileCloudUploadPending() throws {
        for state in [
            CloudFiles.State(uploaded: false), .init(uploading: true), .init(conflict: true),
            .init(stale: true), .init(uploadError: "quota"),
        ] {
            #expect(throws: (any Error).self) { try state.checkMoveTarget("asset") }
        }
        try CloudFiles.State(uploaded: true).checkMoveTarget("asset")
        // Absence of the provider's status must never be treated as proof of upload.
        #expect(CloudFiles.State().uploaded == nil)
    }
}

extension CloudTests {
    @Test(arguments: [Verification.strict, .unchecked])
    func unsyncedFinalFileProtectsWholeBatch(_ mode: Verification) async throws {
        let fx = try Fixture()
        let files = [try fx.file("ready"), try fx.file("pending")]
        var task = fx.job(files)
        task.move = true
        task.verification = mode
        let result = try await CopyWorker.run(task, storage: fx.store)
        #expect(result.moveState == .pending)
        let history = try #require(FinishedTransfer.history(in: fx.store).first)
        var job = history.job
        let local = try #require(job.locations)
        var simulated = local.target
        simulated.cloud = .iCloud
        job.locations = Locations(target: simulated, sources: local.sources)
        try FinishedTransfer(job: job, result: history.result, date: history.date).save(in: fx.store)
        await #expect(throws: CopyIssue.self) {
            try await MoveFinalizer.finish(
                job, storage: fx.store, remove: true,
                cloudState: { url in
                    .init(ubiquitous: true, uploaded: url.lastPathComponent != "pending")
                })
        }
        #expect(files.allSatisfy { fx.manager.fileExists(atPath: $0.path) })
        #expect(FinishedTransfer.history(in: fx.store).first?.result.moveState == .pending)
        let completed = try await MoveFinalizer.finish(
            job, storage: fx.store, remove: true, cloudState: { _ in .init(ubiquitous: true, uploaded: true) })
        #expect(completed.moveState == .moved && completed.removedSources == 2)
        #expect(files.allSatisfy { !fx.manager.fileExists(atPath: $0.path) })
        #expect(try fx.files.count == 2)
    }

    @Test func sourceConflictsDoNotTriggerDownload() async {
        await #expect(throws: CloudWait.self) {
            try await CloudFiles.prepare(
                file, dataless: true, location: .iCloud, status: { _ in },
                read: { _ in .init(ubiquitous: true, notDownloaded: true, conflict: true) },
                request: { _ in Issue.record("Unexpected request for a conflicted source") })
        }
        #expect(throws: CopyIssue.self) { try CloudFiles.State(stale: true).checkMoveSource("sample") }
    }
}

extension CloudTests {
    @Test func unavailableStatusKeysAreProviderSpecific() async throws {
        try await CloudFiles.prepare(
            file, dataless: true, location: .fileProvider, status: { _ in },
            read: { _ in throw POSIXError(.ENOTSUP) }, request: { _ in Issue.record("Not an iCloud item") })
        await #expect(throws: CloudWait.self) {
            try await CloudFiles.prepare(
                file, dataless: true, location: .iCloud, status: { _ in },
                read: { _ in throw POSIXError(.ENETDOWN) }, request: { _ in Issue.record("Status is unavailable") })
        }
    }
}
