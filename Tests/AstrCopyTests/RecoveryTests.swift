import Foundation
import Testing

@testable import AstrCopy

struct RecoveryTests {
    @Test func repairDamagedBytesBeforePublish() async throws {
        let fx = try Fixture()
        let file = try fx.file("snapshot", CopyWorker.blockSize + 1)
        let result = try await CopyWorker.run(
            fx.job([file]), storage: fx.store,
            report: { value in
                if value.stage == "回读校验", value.verified == 0 {
                    do {
                        guard let part = try fx.files.first else {
                            Issue.record("missing temporary")
                            return
                        }
                        let f = try FileHandle(forWritingTo: part)
                        try f.write(contentsOf: Data([54]))
                        try f.close()
                    } catch { Issue.record(error) }
                }
            })
        #expect(result.complete == 1, "\(result.messages)")
        #expect(try Data(contentsOf: file) == Data(contentsOf: fx.target.appending(path: "snapshot")))
    }

    @Test func sourceMutationDuringCopy() async throws {
        let fx = try Fixture()
        let file = try fx.file("active", CopyWorker.blockSize * 2)
        let result = try await CopyWorker.run(
            fx.job([file]), storage: fx.store,
            report: { value in
                if value.stage == "正在复制", value.written == CopyWorker.blockSize {
                    do {
                        let f = try FileHandle(forWritingTo: file)
                        try f.write(contentsOf: Data([0]))
                        try f.close()
                    } catch { Issue.record(error) }
                }
            })
        #expect(result.failures == 1)
        #expect(try Data(contentsOf: file).first == 0)
        #expect(!fx.manager.fileExists(atPath: fx.target.appending(path: "active").path))
    }

    @Test func strictDetectsRestoredModificationTime() async throws {
        let fx = try Fixture()
        let file = try fx.file("input", CopyWorker.blockSize + 1)
        var task = fx.job([file])
        task.strict = true
        try await fx.interrupt(task)
        let first = try Disk.info(file)
        let f = try FileHandle(forWritingTo: file)
        try f.write(contentsOf: Data([0]))
        var dates = [first.st_atimespec, first.st_mtimespec]
        try Disk.check(futimens(f.fileDescriptor, &dates))
        try f.close()
        let result = try await CopyWorker.run(task, storage: fx.store)
        #expect(result.failures == 1)
        #expect(!fx.manager.fileExists(atPath: fx.target.appending(path: "input").path))
    }

    @Test func concurrentTargetAppears() async throws {
        let fx = try Fixture()
        let file = try fx.file("test", CopyWorker.blockSize + 1)
        let dest = fx.target.appending(path: "test")
        let old = Data("someone else".utf8)
        let result = try await CopyWorker.run(
            fx.job([file]), storage: fx.store,
            report: { value in
                if value.stage == "正在复制", value.written == CopyWorker.blockSize {
                    do { try old.write(to: dest, options: .withoutOverwriting) } catch { Issue.record(error) }
                }
            })
        #expect(result.failures == 1)
        #expect(try Data(contentsOf: dest) == old)
        #expect(try Disk.info(file).st_size == CopyWorker.blockSize + 1)
    }

    @Test func onlyRemoveOwnedPartial() async throws {
        let fx = try Fixture()
        let finished = try fx.file("completed")
        let interrupted = try fx.file("interrupted", CopyWorker.blockSize * 2)
        let foreign = fx.target.appending(path: ".safecopy-" + UUID().uuidString + ".part")
        try Data("not ours".utf8).write(to: foreign)
        try await fx.interrupt(fx.job([finished, interrupted]))
        let pending = try #require(Transfer.pending(in: fx.store).first)
        try await Cleanup.discard(pending, storage: fx.store, includingPartials: true)
        #expect(try fx.files.count == 2)
        #expect(try Data(contentsOf: foreign) == Data("not ours".utf8))
        #expect(try Data(contentsOf: fx.target.appending(path: "completed")) == Data(contentsOf: finished))
        #expect(try Disk.info(interrupted).st_size == CopyWorker.blockSize * 2)
        #expect(Transfer.pending(in: fx.store).isEmpty)
    }

    @Test func refuseForeignPartial() async throws {
        let fx = try Fixture()
        let file = try fx.file("test", CopyWorker.blockSize * 2)
        let task = fx.job([file])
        try await fx.interrupt(task)
        let pending = try #require(Transfer.pending(in: fx.store).first)
        let part = try #require(try fx.files.first)
        try fx.manager.moveItem(at: part, to: fx.root.appending(path: "moved"))
        let foreign = Data([2, 3, 4])
        try foreign.write(to: part)
        let result = try await CopyWorker.run(pending, storage: fx.store)
        #expect(result.failures == 1)
        await #expect(throws: CopyIssue.self) {
            try await Cleanup.discard(pending, storage: fx.store, includingPartials: true)
        }
        #expect(try Data(contentsOf: part) == foreign)
    }

    @Test func refuseHardlinkedPartial() async throws {
        let fx = try Fixture()
        let file = try fx.file("a", CopyWorker.blockSize + 2)
        let job = fx.job([file])
        try await fx.interrupt(job)
        let part = try #require(try fx.files.first)
        let alias = fx.root.appending(path: "linked")
        try fx.manager.linkItem(at: part, to: alias)
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.failures == 1)
        #expect(try Disk.info(alias).st_size == CopyWorker.blockSize)
    }

    @Test func compatibleNeverRewritesDamagedData() async throws {
        let fx = try Fixture()
        let file = try fx.file("photo", CopyWorker.blockSize + 32)
        var job = fx.job([file])
        job.direct = true
        try await fx.interrupt(job)
        let target = fx.target.appending(path: "photo")
        let f = try FileHandle(forWritingTo: target)
        try f.write(contentsOf: Data([120]))
        try f.close()
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.failures == 1, "\(result.messages)")
        #expect(try Data(contentsOf: target).first == 120)
        #expect(try Disk.info(target).st_size == CopyWorker.blockSize)
    }

    @Test func compatibleResumeUnjournaledTail() async throws {
        let fx = try Fixture()
        let file = try fx.file("photo", CopyWorker.blockSize + 32)
        var job = fx.job([file])
        job.direct = true
        try await fx.interrupt(job)
        let target = fx.target.appending(path: "photo")
        let f = try FileHandle(forWritingTo: target)
        try f.seekToEnd()
        try f.write(contentsOf: Data(repeating: 35, count: 7))
        try f.close()
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.complete == 1, "\(result.messages)")
        #expect(result.written == 25)
        #expect(try Data(contentsOf: target) == Data(contentsOf: file))
    }

    @Test func completedItemNotTransferredAgain() async throws {
        let fx = try Fixture()
        let small = try fx.file("small", 37)
        let large = try fx.file("large", CopyWorker.blockSize + 33)
        let task = fx.job([small, large])
        try await fx.interrupt(task)
        let smallURL = fx.target.appending(path: "small")
        let stamp = try Disk.info(smallURL)
        let result = try await CopyWorker.run(task, storage: fx.store)
        #expect(result.complete == 2 && result.written == 33)
        #expect(result.reused == CopyWorker.blockSize + 37)
        #expect(try Disk.info(smallURL).st_ino == stamp.st_ino)
    }
}

extension RecoveryTests {
    @Test func retryCanKeepBothAfterDestinationRace() async throws {
        let fx = try Fixture()
        let file = try fx.file("f", CopyWorker.blockSize + 16)
        let task = fx.job([file])
        let destination = fx.target.appending(path: "f")
        try await fx.interrupt(task)
        try Data([1]).write(to: destination)
        let result = try await CopyWorker.run(task, storage: fx.store, ask: { _ in .keep })
        #expect(result.written == 16 && result.reused == CopyWorker.blockSize)
        #expect(try Data(contentsOf: destination) == Data([1]))
        #expect(try Data(contentsOf: fx.target.appending(path: "f 2")) == Data(contentsOf: file))
    }

    @Test func initialSkipIsSticky() async throws {
        let fx = try Fixture()
        let file = try fx.file("f")
        let second = try fx.file("s", CopyWorker.blockSize + 16)
        let destination = fx.target.appending(path: "f")
        try Data([1]).write(to: destination)
        let task = fx.job([file, second])
        try await fx.interrupt(task)
        try fx.manager.removeItem(at: destination)
        let result = try await CopyWorker.run(task, storage: fx.store)
        #expect(result.skipped == 1 && result.complete == 1)
        #expect(!fx.manager.fileExists(atPath: destination.path))
    }

    @Test func compatibleMustNotClobberAnExistingFile() async throws {
        let fx = try Fixture()
        let file = try fx.file("record")
        var task = fx.job([file])
        task.direct = true
        let existing = fx.target.appending(path: "record")
        try Data([89]).write(to: existing)
        let result = try await CopyWorker.run(task, storage: fx.store)
        #expect(result.skipped == 1 && result.written == 0)
        #expect(try Data(contentsOf: existing) == Data([89]))
    }
}

extension RecoveryTests {
    @Test func readOnlyFileCanBePublishedAfterNameRace() async throws {
        let fx = try Fixture()
        let source = try fx.file("read-only.txt", CopyWorker.blockSize + 128)
        try Disk.check(chmod(source.path, 0o444))
        var task = fx.job([source])
        task.keepPermissions = true
        let other = fx.target.appending(path: "read-only.txt")
        let simultaneous = Data("另一程序".utf8)
        let first = try await CopyWorker.run(
            task, storage: fx.store,
            report: { info in
                if info.stage == "正在复制" && info.written == CopyWorker.blockSize {
                    do { try simultaneous.write(to: other, options: .withoutOverwriting) } catch {
                        Issue.record(error)
                    }
                }
            })
        #expect(first.failures == 1)
        let next = try await CopyWorker.run(task, storage: fx.store, ask: { _ in .keep })
        #expect(next.failures == 0, "\(next.messages)")
        #expect(next.complete == 1 && next.written == 0)
        let copy = fx.target.appending(path: "read-only 2.txt")
        #expect(try Data(contentsOf: other) == simultaneous)
        #expect(try Data(contentsOf: copy) == Data(contentsOf: source))
        #expect(try Disk.info(copy).st_mode & 0o777 == 0o444)
    }
}
