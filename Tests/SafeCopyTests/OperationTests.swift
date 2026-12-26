import Foundation
import Testing

@testable import SafeCopy

struct OperationTests {
    @Test func moveNestedTreeOnlyAfterConfirmation() async throws {
        let fx = try Fixture()
        _ = try fx.file("a")
        try fx.manager.createDirectory(at: fx.source.appending(path: "目录/空"), withIntermediateDirectories: true)
        try Data([19, 11]).write(to: fx.source.appending(path: "目录/1"))
        var job = fx.job([fx.source])
        job.move = true
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.moveState == .pending)
        let saved = try #require(FinishedTransfer.history(in: fx.store).first)
        #expect(saved.job.strict && fx.manager.fileExists(atPath: fx.source.path))
        let moved = try await MoveFinalizer.finish(saved.job, storage: fx.store, remove: true)
        #expect(moved.moveState == .moved && moved.removedSources == 2)
        #expect(!fx.manager.fileExists(atPath: fx.source.path))
        #expect(try Data(contentsOf: fx.target.appending(path: "相机/目录/1")) == Data([19, 11]))
        #expect(fx.manager.fileExists(atPath: fx.target.appending(path: "相机/目录/空").path))
        await #expect(throws: CopyIssue.self) {
            try await MoveFinalizer.finish(saved.job, storage: fx.store, remove: true)
        }
    }

    @Test(arguments: [false, true])
    func changedLastItemBlocksWholeBatch(changeSource: Bool) async throws {
        let fx = try Fixture()
        let a = try fx.file("1")
        let b = try fx.file("2")
        var job = fx.job([a, b])
        job.move = true
        _ = try await CopyWorker.run(job, storage: fx.store)
        let saved = try #require(FinishedTransfer.history(in: fx.store).first)
        let changed = changeSource ? b : fx.target.appending(path: "2")
        let s = try Disk.info(changed)
        let f = try FileHandle(forWritingTo: changed)
        try f.write(contentsOf: Data([255]))
        var t = [s.st_atimespec, s.st_mtimespec]
        try Disk.check(futimens(f.fileDescriptor, &t))
        try f.close()
        await #expect(throws: CopyIssue.self) {
            try await MoveFinalizer.finish(saved.job, storage: fx.store, remove: true)
        }
        #expect(fx.manager.fileExists(atPath: a.path) && fx.manager.fileExists(atPath: b.path))
        let retained = try await MoveFinalizer.finish(saved.job, storage: fx.store, remove: false)
        #expect(retained.moveState == .retained)
    }

    @Test func noMoveAfterSkip() async throws {
        let fx = try Fixture()
        let a = try fx.file("a")
        let b = try fx.file("b")
        try Data([122]).write(to: fx.target.appending(path: "a"))
        var job = fx.job([a, b])
        job.move = true
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.moveState == .retained && result.skipped == 1)
        let finished = try #require(FinishedTransfer.history(in: fx.store).first)
        await #expect(throws: CopyIssue.self) {
            try await MoveFinalizer.finish(finished.job, storage: fx.store, remove: true)
        }
        #expect(fx.manager.fileExists(atPath: a.path) && fx.manager.fileExists(atPath: b.path))
    }

    @Test func overwritePreservesOriginalUntilCommitAndResumes() async throws {
        let fx = try Fixture()
        let a = try fx.file("photo.jpg", CopyWorker.blockSize + 75)
        let b = fx.target.appending(path: "photo.jpg")
        let original = Data([3, 4, 5])
        try original.write(to: b)
        var job = fx.job([a])
        job.collision = .overwrite
        try await fx.interrupt(job)
        #expect(try Data(contentsOf: b) == original)
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.complete == 1 && result.written == 75, "\(result.messages)")
        #expect(try Data(contentsOf: b) == Data(contentsOf: a))
        let backup = try #require(try fx.files.first { $0.lastPathComponent.contains("旧版") })
        #expect(try Data(contentsOf: backup) == original)
    }

    @Test func replacedTargetBlocksOverwrite() async throws {
        let fx = try Fixture()
        let a = try fx.file("clip", CopyWorker.blockSize + 1)
        let b = fx.target.appending(path: "clip")
        try Data([8]).write(to: b)
        var job = fx.job([a])
        job.collision = .overwrite
        try await fx.interrupt(job)
        try Data([12, 13]).write(to: b, options: .atomic)
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.failures == 1)
        #expect(try Data(contentsOf: b) == Data([12, 13]))
    }

    @Test func mergeDoesNotRemoveUnrelatedFiles() async throws {
        let fx = try Fixture()
        _ = try fx.file("a")
        let folder = fx.target.appending(path: "相机")
        try fx.manager.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([1]).write(to: folder.appending(path: "a"))
        try Data([2]).write(to: folder.appending(path: "other"))
        var job = fx.job([fx.source])
        job.collision = .differentSize
        job.keepPrevious = false
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.complete == 1, "\(result.messages)")
        #expect(try Data(contentsOf: folder.appending(path: "other")) == Data([2]))
        #expect(try fx.manager.contentsOfDirectory(atPath: folder.path).count == 2)
        job = fx.job([fx.source])
        job.collision = .differentSize
        let again = try await CopyWorker.run(job, storage: fx.store)
        #expect(again.skipped == 1)
    }

    @Test func directModeCannotOverwrite() async throws {
        let fx = try Fixture()
        var job = fx.job([try fx.file()])
        job.direct = true
        job.collision = .overwrite
        await #expect(throws: CopyIssue.self) { try await CopyWorker.run(job, storage: fx.store) }
        #expect(try fx.files.isEmpty)
    }
}

extension OperationTests {
    @Test func interruptedRemovalNeverRestarts() async throws {
        let fx = try Fixture()
        let a = try fx.file("first")
        let b = try fx.file("last")
        var job = fx.job([a, b])
        job.move = true
        _ = try await CopyWorker.run(job, storage: fx.store)
        let saved = try #require(FinishedTransfer.history(in: fx.store).first)
        let task = Task {
            try await MoveFinalizer.finish(saved.job, storage: fx.store, remove: true) { line in
                if line == "已清理 1 个来源文件" { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        let after = try #require(FinishedTransfer.history(in: fx.store).first)
        #expect(after.result.moveState == .interrupted && after.result.removedSources == 1)
        #expect(!fx.manager.fileExists(atPath: a.path) && fx.manager.fileExists(atPath: b.path))
        await #expect(throws: CopyIssue.self) {
            try await MoveFinalizer.finish(after.job, storage: fx.store, remove: true)
        }
        #expect(fx.manager.fileExists(atPath: b.path))
        let review = try await TargetReview.run(after.job, storage: fx.store)
        #expect(review.passed == 2)
    }

    @Test func interruptedExchangeRescuesOriginal() async throws {
        let fx = try Fixture()
        let a = try fx.file("a", CopyWorker.blockSize + 5)
        let dest = fx.target.appending(path: "a")
        try Data([95]).write(to: dest)
        var job = fx.job([a])
        job.collision = .overwrite
        try await fx.interrupt(job)
        let db = try Journal(job.url(in: fx.store, suffix: ".sqlite"), readOnly: true)
        let entry: CopyWorker.Receipt = try #require(try db.get("item/1"))
        let backup = fx.target.appending(path: try #require(entry.backup))
        try Data([99]).write(to: backup)
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.failures == 1)
        #expect(try Data(contentsOf: dest) == Data(contentsOf: a))
        #expect(try Data(contentsOf: backup) == Data([99]))
        #expect(try Data(contentsOf: fx.target.appending(path: entry.temporary)) == Data([95]))
        try fx.manager.moveItem(at: backup, to: fx.root.appending(path: "foreign"))
        let resumed = try await CopyWorker.run(job, storage: fx.store)
        #expect(resumed.complete == 1 && resumed.written == 0)
        #expect(try Data(contentsOf: backup) == Data([95]))
    }

    @Test func changedAfterFirstValidationLeavesSourceIntact() async throws {
        let fx = try Fixture()
        let file = try fx.file("photo")
        var job = fx.job([file])
        job.move = true
        _ = try await CopyWorker.run(job, storage: fx.store)
        let saved = try #require(FinishedTransfer.history(in: fx.store).first)
        let target = fx.target.appending(path: "photo")
        await #expect(throws: CopyIssue.self) {
            try await MoveFinalizer.finish(saved.job, storage: fx.store, remove: true) { line in
                if line.hasPrefix("正在清理") { try? Data([19]).write(to: target, options: .atomic) }
            }
        }
        #expect(fx.manager.fileExists(atPath: file.path))
    }

    @Test func conditionalRulesAndFolderAsk() async throws {
        let fx = try Fixture()
        let file = try fx.file("manual")
        let directory = fx.target.appending(path: fx.source.lastPathComponent)
        try fx.manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = directory.appending(path: "manual")
        try Data([5]).write(to: dest)
        try fx.manager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 500)], ofItemAtPath: dest.path)
        var task = fx.job([fx.source])
        task.keepPrevious = false
        let first = try await CopyWorker.run(task, storage: fx.store, ask: { $0.folder ? .merge : .newer })
        #expect(first.skipped == 1)
        let next = try await CopyWorker.run(
            fx.job([fx.source]), storage: fx.store, ask: { $0.folder ? .merge : .larger })
        #expect(next.complete == 1)
        #expect(try Data(contentsOf: dest) == Data(contentsOf: file))
    }
}
