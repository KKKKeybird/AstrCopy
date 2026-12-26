import Foundation
import Testing

@testable import AstrCopy

struct RelocationTests {
    @Test func bothPathsChangeWithAnIncompleteNestedFile() async throws {
        let fx = try Fixture()
        let folder = fx.source.appending(path: "影像 100% #?目录")
        let nested = folder.appending(path: "子目录")
        try fx.manager.createDirectory(at: nested, withIntermediateDirectories: true)
        let data = Data(repeating: 0x3F, count: CopyWorker.blockSize + 41)
        let file = nested.appending(path: "视频 %23.mkv")
        try data.write(to: file)
        let small = try fx.file("封面.jpeg")
        var job = fx.job([small, folder])
        job.strict = true
        try await fx.interrupt(job)
        let pending = try #require(Transfer.pending(in: fx.store).first)
        let original = try #require(pending.sourceParents.first)
        let newSource = fx.root.appending(path: "相机-1")
        let newTarget = fx.root.appending(path: "备份-1")
        try fx.manager.moveItem(at: fx.target, to: newTarget)
        try fx.manager.moveItem(at: fx.source, to: newSource)
        let located = try await pending.confirmedSources(from: original, in: newSource)
        try await located.saveRelocation(in: fx.store)
        let reopened = try #require(Transfer.pending(in: fx.store).first)
        let next = try await reopened.confirmedTarget(newTarget)
        try await next.saveRelocation(in: fx.store)
        let result = try await CopyWorker.run(next, storage: fx.store)
        #expect(result.complete == 2 && result.failures == 0, "\(result.messages)")
        #expect(result.written == 41 && result.reused == CopyWorker.blockSize + 5)
        #expect(result.recent.allSatisfy { $0.source.contains("相机-1/") && $0.target?.contains("备份-1/") == true })
        #expect(try Data(contentsOf: newTarget.appending(path: "影像 100% #?目录/子目录/视频 %23.mkv")) == data)
        #expect(!fx.manager.fileExists(atPath: fx.target.path))
        #expect(!fx.manager.fileExists(atPath: fx.source.path))
    }

    @Test func unchangedNameAndBytesCannotAuthorizeDifferentStorage() async throws {
        let fx = try Fixture()
        let file = try fx.file("记录.bin", CopyWorker.blockSize + 5)
        try await fx.interrupt(fx.job([file]))
        let job = try #require(Transfer.pending(in: fx.store).first)
        let foreign = fx.root.appending(path: "同名副本")
        try fx.manager.copyItem(at: fx.source, to: foreign)
        let parent = try #require(job.sourceParents.first)
        await #expect(throws: CopyIssue.self) {
            try await job.confirmedSources(from: parent, in: foreign)
        }
        await #expect(throws: CopyIssue.self) {
            try await job.confirmedTarget(foreign)
        }
        let part = try #require(try fx.files.first)
        #expect(try Disk.info(part).st_size == CopyWorker.blockSize)
        let done = try await CopyWorker.run(job, storage: fx.store)
        #expect(done.complete == 1 && done.written == 5)
        await #expect(throws: CopyIssue.self) { try await job.saveRelocation(in: fx.store) }
        #expect(Transfer.pending(in: fx.store).isEmpty)
    }

    @Test func independentSourceGroupsAndQueueBeforeFirstScan() async throws {
        let fx = try Fixture()
        let a = try fx.file("A")
        let b = fx.root.appending(path: "B")
        try Data([0xFF]).write(to: b)
        let job = try await fx.job([a, b]).pinned()
        try job.save(in: fx.store)
        #expect(job.sourceParents.count == 2)
        let moved = fx.root.appending(path: "相机-2")
        try fx.manager.moveItem(at: fx.source, to: moved)
        let next = try await job.confirmedSources(from: job.sourceParents[0], in: moved)
        #expect(next.sources[1] == job.sources[1])
        try await next.saveRelocation(in: fx.store)
        let result = try await CopyWorker.run(next, storage: fx.store)
        #expect(result.complete == 2 && result.failures == 0)
    }

    @Test func relocationKeepsStateAcrossInventoryPages() async throws {
        let fx = try Fixture()
        let folder = fx.source.appending(path: "pics")
        try fx.manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in 0..<143 {
            try Data([UInt8(n)]).write(to: folder.appending(path: String(n)))
        }
        let large = try fx.file("first", CopyWorker.blockSize + 10)
        try await fx.interrupt(fx.job([large, folder]))
        let job = try #require(Transfer.pending(in: fx.store).first)
        let nextParent = fx.root.appending(path: "相机-1")
        try fx.manager.moveItem(at: fx.source, to: nextParent)
        let next = try await job.confirmedSources(from: job.sourceParents[0], in: nextParent)
        try await next.saveRelocation(in: fx.store)
        let result = try await CopyWorker.run(next, storage: fx.store)
        #expect(result.complete == 144 && result.reused == CopyWorker.blockSize, "\(result.messages)")
        for n in 0..<143 {
            #expect(try Data(contentsOf: fx.target.appending(path: "pics/\(n)")) == Data([UInt8(n)]))
        }
    }
}
