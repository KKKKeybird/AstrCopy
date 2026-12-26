import Foundation
import Testing

@testable import SafeCopy

struct TargetReviewTests {
    @Test func readsOnlyCompletedTargetsEvenWhenSourceIsGone() async throws {
        let fx = try Fixture()
        for number in 0..<136 { _ = try fx.file("frame-\(number).jpg", number) }
        _ = try fx.file("特殊\n空 格%#?", CopyWorker.blockSize + 13)
        let job = fx.job([fx.source])
        let done = try await CopyWorker.run(job, storage: fx.store)
        try fx.manager.moveItem(at: fx.source, to: fx.root.appending(path: "offline"))
        let review = try await TargetReview.run(job, storage: fx.store)
        #expect(review.count == 137 && review.passed == 137 && review.failed == 0)
        #expect(review.read == done.total && review.fraction == 1)
        #expect(review.problems.isEmpty)
    }

    @Test func sameSizeDamageAndMissingFilesAreReportedWithoutRepair() async throws {
        let fx = try Fixture()
        let files = try ["new", "missing", "good", "changed"].map { try fx.file($0) }
        let job = fx.job(files)
        _ = try await CopyWorker.run(job, storage: fx.store)
        let original = try Data(contentsOf: job.url(in: fx.store, suffix: ".done"))
        let changed = fx.target.appending(path: "changed")
        let changedBytes = Data("12345".utf8)
        let before = try Disk.info(changed)
        let handle = try FileHandle(forWritingTo: changed)
        try handle.write(contentsOf: changedBytes)
        var dates = [before.st_atimespec, before.st_mtimespec]
        try Disk.check(futimens(handle.fileDescriptor, &dates))
        try handle.close()
        try fx.manager.removeItem(at: fx.target.appending(path: "missing"))
        try Data([0]).write(to: fx.target.appending(path: "new"))
        let review = try await TargetReview.run(job, storage: fx.store)
        #expect(review.passed == 1 && review.failed == 3)
        #expect(review.problems.map(\.path) == ["new", "missing", "changed"])
        #expect(review.problems.last?.reason.contains("SHA-256") == true)
        #expect(try Data(contentsOf: changed) == changedBytes)
        #expect(try Data(contentsOf: job.url(in: fx.store, suffix: ".done")) == original)
        #expect(!fx.manager.fileExists(atPath: fx.target.appending(path: "missing").path))
    }

    @Test func excludesSkippedFilesFromReview() async throws {
        let fx = try Fixture()
        let files = try [fx.file("yes"), fx.file("no", 7)]
        try Data([0]).write(to: fx.target.appending(path: "no"))
        let job = fx.job(files)
        _ = try await CopyWorker.run(job, storage: fx.store)
        let review = try await TargetReview.run(job, storage: fx.store)
        #expect(review.total == 1 && review.passed == 1 && review.bytes == 5)
    }

    @Test func refusesSubstitutedRootAndIntermediateLink() async throws {
        let fx = try Fixture()
        _ = try fx.file("same")
        let job = fx.job([fx.source])
        _ = try await CopyWorker.run(job, storage: fx.store)
        let copy = fx.target.appending(path: fx.source.lastPathComponent)
        try fx.manager.moveItem(at: copy, to: fx.root.appending(path: "unreachable"))
        try fx.manager.createSymbolicLink(at: copy, withDestinationURL: fx.source)
        let review = try await TargetReview.run(job, storage: fx.store)
        #expect(review.failed == 1 && review.read == 0)
        try fx.manager.moveItem(at: fx.target, to: fx.root.appending(path: "unmounted"))
        try fx.manager.createDirectory(at: fx.target, withIntermediateDirectories: true)
        await #expect(throws: CopyIssue.self) { try await TargetReview.run(job, storage: fx.store) }
    }

    @Test func incompleteJournalCannotReportSuccess() async throws {
        let fx = try Fixture()
        let job = fx.job([try fx.file()])
        _ = try await CopyWorker.run(job, storage: fx.store)
        let db = try Journal(job.url(in: fx.store, suffix: ".sqlite"))
        try db.clearResult(1)
        await #expect(throws: CopyIssue.self) { try await TargetReview.run(job, storage: fx.store) }
    }

    @Test func reviewRefusesUntrustedRelativePaths() {
        for path in ["/sibling/file", "/root/../escape", "/root//abs", "/root/.", "/root/bad\0file"] {
            let row = ResultRow(id: 1, source: "", target: path, size: 0, status: .copied, message: "")
            #expect(throws: CopyIssue.self) { _ = try row.relativeTarget(under: "/root") }
        }
    }
}
