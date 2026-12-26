import Foundation
import Testing

@testable import SafeCopy

struct EngineTests {
    @Test func regularAndEmpty() async throws {
        let fx = try Fixture()
        let source = try fx.file("movie.final.mov", 12345)
        let zero = try fx.file("empty", 0)
        var job = fx.job([source, zero])
        job.strict = true
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.failures == 0, "\(result.messages)")
        #expect(result.complete == 2)
        #expect(result.written == 12345 && result.verified == 12345)
        #expect(Transfer.pending(in: fx.store).isEmpty)
        for url in [source, zero] {
            let copy = fx.target.appending(path: url.lastPathComponent)
            #expect(try Data(contentsOf: copy) == Data(contentsOf: url))
            #expect(try Fingerprint(Disk.info(copy)).nanos == Fingerprint(Disk.info(url)).nanos)
        }
    }

    @Test func tree() async throws {
        let fx = try Fixture()
        let file = try fx.file(".hidden")
        try fx.manager.createDirectory(at: fx.source.appending(path: "A/B"), withIntermediateDirectories: true)
        let result = try await CopyWorker.run(fx.job([fx.source]), storage: fx.store)
        #expect(result.complete == 1, "\(result.messages)")
        #expect(try Data(contentsOf: fx.target.appending(path: "相机/.hidden")) == Data(contentsOf: file))
        #expect(fx.manager.fileExists(atPath: fx.target.appending(path: "相机/A/B").path))
    }

    @Test func neverOverwrite() async throws {
        let fx = try Fixture()
        let src = try fx.file("clip.mov")
        let victim = fx.target.appending(path: "clip.mov")
        let old = Data([1, 2, 3])
        try old.write(to: victim)
        let skip = try await CopyWorker.run(fx.job([src]), storage: fx.store, ask: { _ in .skip })
        #expect(skip.skipped == 1 && skip.written == 0)
        var keep = fx.job([src])
        keep.collision = .keep
        let second = try await CopyWorker.run(keep, storage: fx.store)
        #expect(second.complete == 1, "\(second.messages)")
        #expect(try Data(contentsOf: victim) == old)
        #expect(try Data(contentsOf: fx.target.appending(path: "clip 2.mov")) == Data(contentsOf: src))
    }

    @Test func rejectNestedDestinations() async throws {
        let fx = try Fixture()
        let file = try fx.file()
        var job = fx.job([fx.root])
        await #expect(throws: CopyIssue.self) {
            try await CopyWorker.run(job, storage: fx.store)
        }
        job = fx.job([file])
        job.destination = fx.source
        await #expect(throws: CopyIssue.self) {
            try await CopyWorker.run(job, storage: fx.store)
        }
        #expect(try fx.files.isEmpty)
    }

    @Test func symlinksNeverFollowed() async throws {
        let fx = try Fixture()
        let url = fx.source.appending(path: "link")
        try fx.manager.createSymbolicLink(at: url, withDestinationURL: fx.target)
        await #expect(throws: CopyIssue.self) {
            try await CopyWorker.run(fx.job([url]), storage: fx.store)
        }
        let result = try await CopyWorker.run(fx.job([fx.source]), storage: fx.store)
        #expect(result.failures == 1)
        #expect(!fx.manager.fileExists(atPath: fx.target.appending(path: "相机/link").path))
    }

    @Test(arguments: [false, true])
    func checkpoint(corrupt: Bool) async throws {
        let fx = try Fixture()
        let chunk = CopyWorker.blockSize
        let file = try fx.file("image.dat", 2 * chunk + 17)
        let task = fx.job([file])
        try await fx.interrupt(task)
        let part = try #require(try fx.files.first)
        #expect(part.pathExtension == "part")
        #expect(try Disk.info(part).st_size == Int64(chunk))
        if corrupt {
            let handle = try FileHandle(forWritingTo: part)
            try handle.write(contentsOf: Data([109]))
            try handle.close()
        }
        let recovered = try #require(Transfer.pending(in: fx.store).first)
        let result = try await CopyWorker.run(recovered, storage: fx.store)
        #expect(result.complete == 1, "\(result.messages)")
        #expect(result.reused == (corrupt ? 0 : Int64(chunk)))
        #expect(result.written == Int64((corrupt ? 2 : 1) * chunk + 17))
        #expect(try Data(contentsOf: file) == Data(contentsOf: fx.target.appending(path: "image.dat")))
    }

    @Test func sourceChangedBeforeResume() async throws {
        let fx = try Fixture()
        let file = try fx.file("changing", CopyWorker.blockSize + 13)
        let task = fx.job([file])
        try await fx.interrupt(task)
        try Data([42]).write(to: file)
        let result = try await CopyWorker.run(task, storage: fx.store)
        #expect(result.failures == 1 && result.complete == 0)
        #expect(try Data(contentsOf: file) == Data([42]))
        #expect(!fx.manager.fileExists(atPath: fx.target.appending(path: "changing").path))
    }

    @Test func sameNameDifferentDestination() async throws {
        let fx = try Fixture()
        let file = try fx.file("replace", CopyWorker.blockSize * 2)
        let task = fx.job([file])
        try await fx.interrupt(task)
        try fx.manager.moveItem(at: fx.target, to: fx.root.appending(path: "old"))
        try fx.manager.createDirectory(at: fx.target, withIntermediateDirectories: false)
        await #expect(throws: CopyIssue.self) {
            try await CopyWorker.run(task, storage: fx.store)
        }
        #expect(try fx.files.isEmpty)
    }
}
