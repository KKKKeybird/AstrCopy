import AppKit
import Testing

@testable import SafeCopy

@MainActor
struct QueueTests {
    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<1000 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CopyIssue("condition timed out")
    }

    private func makeWorkspace(_ fx: Fixture) throws -> Workspace {
        let prefs = try #require(UserDefaults(suiteName: "top.keybird.SafeCopy.Test." + fx.root.lastPathComponent))
        return Workspace(storage: fx.store, preferences: prefs)
    }

    @Test func actualDropProvider() async throws {
        let fx = try Fixture()
        let f1 = try fx.file("源一%?.mov")
        let f2 = try fx.file("源二.txt")
        let session = Session()
        let selected = [f1, f2].map { NSItemProvider(object: $0 as NSURL) }
        #expect(session.receive(selected, asTarget: false))
        #expect(session.receive([NSItemProvider(object: fx.target as NSURL)], asTarget: true))
        #expect(!session.canStart)
        try await wait { session.pendingDrop == 0 && !session.checkingDestination }
        #expect(session.sources.map(\.path) == [f1.path, f2.path], "\(session.notice ?? "")")
        #expect(try session.destination?.path == Disk.canonical(fx.target).path)
        #expect(session.canStart)
        #expect(!session.receive(selected, asTarget: true))
        #expect(session.sources.count == 2)
        #expect(try fx.files.isEmpty)
        session.invalidate()
    }

    @Test func queueConflictAndHistory() async throws {
        let fx = try Fixture()
        let old = Data("existing".utf8)
        try old.write(to: fx.target.appending(path: "a"))
        let board = try makeWorkspace(fx)
        defer { board.clearRecent() }
        let first = board.current
        first.append([try fx.file("a")])
        first.chooseTarget([fx.target])
        try await wait { first.canStart }
        board.start(first)
        try await wait { first.conflictName == "a" }
        #expect(board.running === first)
        board.prepare([try fx.file("b")])
        let second = board.current
        #expect(first !== second)
        second.chooseTarget([fx.target])
        try await wait { second.canStart }
        board.start(second)
        try await wait { second.state == .queued }
        #expect(try fx.files.count == 1)
        #expect(Transfer.pending(in: fx.store).count == 2)
        first.resolve(.keep)
        try await wait { first.state == .finished && second.state == .finished }
        #expect(try Data(contentsOf: fx.target.appending(path: "a")) == old)
        #expect(try fx.files.count == 3)
        #expect(board.history.count == 2 && board.running == nil)
        board.clearHistory()
        #expect(board.history.isEmpty && board.sessions.count == 1)
        #expect(try fx.files.count == 3)
    }

    @Test func cancellingOutstandingConflict() async throws {
        let fx = try Fixture()
        let board = try makeWorkspace(fx)
        defer { board.clearRecent() }
        let session = board.current
        let src = try fx.file("same")
        try Data([22]).write(to: fx.target.appending(path: "same"))
        session.append([src])
        session.chooseTarget([fx.target])
        try await wait { session.canStart }
        board.start(session)
        try await wait { session.conflictName != nil }
        board.pause(session)
        try await wait { session.state == .paused }
        #expect(board.running == nil)
        #expect(session.conflictName == nil)
        let restored = try makeWorkspace(fx)
        #expect(restored.current.id == session.id)
        restored.start(restored.current)
        try await wait { restored.current.conflictName != nil }
        restored.current.resolve(.skip)
        try await wait { restored.current.state == .finished }
        #expect(restored.current.progress.skipped == 1)
        #expect(try Disk.info(src).st_size == 5)
    }

    @Test func replacementAfterSelection() async throws {
        let fx = try Fixture()
        let board = try makeWorkspace(fx)
        defer { board.clearRecent() }
        let session = board.current
        session.append([try fx.file()])
        session.chooseTarget([fx.target])
        try await wait { session.canStart }
        let old = fx.root.appending(path: "moved")
        try fx.manager.moveItem(at: fx.target, to: old)
        try fx.manager.createDirectory(at: fx.target, withIntermediateDirectories: false)
        board.start(session)
        try await wait { session.state != .preparing }
        #expect(session.state == .draft)
        #expect(session.notice?.contains("替换") == true)
        #expect(try fx.files.isEmpty)
    }

    @Test func exclusiveLease() throws {
        let fx = try Fixture()
        let task = fx.job([try fx.file()])
        let lease = try JobLease(task, storage: fx.store)
        _ = withExtendedLifetime(lease) {
            #expect(throws: CopyIssue.self) { _ = try JobLease(task, storage: fx.store) }
        }
    }
}

extension QueueTests {
    @Test func noNewWritesWhenDriveOffline() async throws {
        let fx = try Fixture()
        let item = try fx.file("offline")
        var task = try await fx.job([item]).pinned()
        let locations = try #require(task.locations)
        let original = locations.target
        let external = Endpoint(
            root: original.root, volume: original.volume, share: nil,
            network: false, removable: true, birth: original.birth)
        task.locations = Locations(target: external, sources: locations.sources)
        try task.save(in: fx.store)
        try fx.manager.moveItem(at: fx.target, to: fx.root.appending(path: "unmounted"))
        let board = try makeWorkspace(fx)
        let session = board.current
        session.progress.written = 3
        session.progress.total = 5
        board.start(session)
        try await wait { session.state == .waiting }
        #expect(!fx.manager.fileExists(atPath: fx.target.path))
        #expect(session.progress.written == 3 && session.progress.total == 5)
        #expect(board.running == nil)
        board.pause(session)
        #expect(session.state == .paused && session.waitingTask == nil)
        #expect(try Disk.info(item).st_size == 5)
    }

    @Test func pausingDoesNotAnswerAConflict() async throws {
        let fx = try Fixture()
        let board = try makeWorkspace(fx)
        defer { board.clearRecent() }
        let session = board.current
        session.append([try fx.file("duplicate")])
        try Data([1]).write(to: fx.target.appending(path: "duplicate"))
        session.chooseTarget([fx.target])
        try await wait { session.canStart }
        board.start(session)
        try await wait { session.conflictName != nil }
        session.applyToRest = true
        board.pause(session)
        try await wait { session.state == .paused }
        #expect(session.decision == nil)
        board.start(session)
        try await wait { session.conflictName != nil }
        session.resolve(.keep)
        try await wait { session.state == .finished }
        #expect(try fx.files.count == 2)
    }

    @Test func limitAndShutdown() async throws {
        let fx = try Fixture()
        let board = try makeWorkspace(fx)
        defer { board.clearRecent() }
        let session = board.current
        let source = try fx.file("large", CopyWorker.blockSize * 4)
        session.append([source])
        session.chooseTarget([fx.target])
        session.limitMiB = 10
        try await wait { session.canStart }
        board.start(session)
        try await wait { session.progress.written > 0 }
        board.beginShutdown()
        try await wait { board.running == nil }
        #expect(session.state == .paused)
        #expect(!fx.manager.fileExists(atPath: fx.target.appending(path: "large").path))
        let pending = try #require(Transfer.pending(in: fx.store).first)
        #expect(pending.limitMiB == 10)
        let record = try #require(await Results.snapshot(pending, storage: fx.store))
        #expect(record.written > 0 && record.written < 4 * CopyWorker.blockSize)
    }
}
