import Foundation
import Testing
@testable import SafeCopy

struct ResultsTests {
    @Test func paginationAndExport() async throws {
        let fx = try Fixture()
        for i in 0..<263 { _ = try fx.file("entry-\(i)") }
        _ = try fx.file("换行\n特殊\"#%?房间")
        let job = fx.job([fx.source])
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.complete == 264 && result.failures == 0, "\(result.messages)")
        let records = FinishedTransfer.history(in: fx.store)
        #expect(records.count == 1)
        let page = try await Results.load(job, storage: fx.store, status: .copied, after: 0)
        #expect(page.count == 101)
        let second = try await Results.load(job, storage: fx.store, status: nil, after: page[99].id)
        #expect(second.first?.id == page.last?.id)
        let failed = try await Results.load(job, storage: fx.store, status: .failed, after: 0)
        #expect(failed.isEmpty)
        let url = fx.root.appending(path: "report.json")
        try await Results.export(job, storage: fx.store, to: url)
        let decoded = try JSONDecoder().decode([ResultRow].self, from: Data(contentsOf: url))
        #expect(decoded.count == 264)
        #expect(decoded.contains { $0.source.hasSuffix("换行\n特殊\"#%?房间") })
        await #expect(throws: (any Error).self) { try await Results.export(job, storage: fx.store, to: url) }
        try job.forget(in: fx.store)
        #expect(FinishedTransfer.history(in: fx.store).isEmpty)
        #expect(try fx.files.count == 1)
    }

    @Test func xattrAndDates() async throws {
        let fx = try Fixture()
        let file = try fx.file()
        let original = Data("metadata".utf8)
        let attr = "user.safecopy.test"
        try original.withUnsafeBytes { bytes in
            try Disk.check(setxattr(file.path, attr, bytes.baseAddress, bytes.count, 0, 0))
        }
        let result = try await CopyWorker.run(fx.job([file]), storage: fx.store)
        #expect(result.complete == 1)
        let target = fx.target.appending(path: file.lastPathComponent)
        var value = Data(count: original.count)
        let count = value.withUnsafeMutableBytes { getxattr(target.path, attr, $0.baseAddress, $0.count, 0, 0) }
        #expect(count == original.count && value == original)
        #expect(try Disk.info(file).st_mtimespec.tv_sec == Disk.info(target).st_mtimespec.tv_sec)
    }

    @Test func volumeEvidence() throws {
        let fx = try Fixture()
        let local = try Endpoint.read(fx.target)
        let other = local.root.mounted(on: local.root.device + 1)
        func endpoint(_ file: FileID, _ uuid: String?, _ share: String?) -> Endpoint {
            Endpoint(root: file, volume: uuid, share: share, network: share != nil,
                     removable: true, birth: local.birth)
        }
        let share = "smb://host/photos"
        let network = endpoint(local.root,nil,share)
        #expect(network.matches(endpoint(other,nil,share), readOnly: true))
        #expect(!network.matches(endpoint(other,nil,share)))
        #expect(!network.matches(endpoint(local.root,nil,"smb://other/photos"), readOnly: true))
        #expect(!endpoint(local.root,"A",nil).matches(endpoint(local.root,"B",nil)))
        #expect(endpoint(local.root,"A",nil).matches(endpoint(other,"A",nil)))
        #expect(Endpoint.sanitizedShare(URL(string:"smb://sample@example.test/photos?demo=1")) == "smb://example.test/photos")
    }

    @Test func recoverableErrors() {
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                            userInfo: [NSUnderlyingErrorKey: POSIXError(.ETIMEDOUT)])
        #expect(TransferFailure.connection(error))
        #expect(TransferFailure.space(POSIXError(.ENOSPC)))
        #expect(TransferFailure.shouldStop(POSIXError(.ENXIO), external: true))
        #expect(!TransferFailure.connection(POSIXError(.EPERM)))
    }
}
