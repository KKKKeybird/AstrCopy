import AppKit
import Testing

@testable import AstrCopy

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

extension QueueTests {
    @Test func parallelismSelectionIsBoundedAndPersists() throws {
        let fixture = try Fixture()
        let prefs = try #require(
            UserDefaults(suiteName: "top.keybird.SafeCopy.Test." + fixture.root.lastPathComponent))
        defer { prefs.removeObject(forKey: "parallelism") }
        let board = Workspace(storage: fixture.store, preferences: prefs)
        let selection: ReferenceWritableKeyPath<Workspace, Int> = \Workspace.parallelism
        #expect(board[keyPath: selection] == 2)
        for (value, expected) in [(0, 1), (5, 4), (3, 3), (2, 2)] {
            board[keyPath: selection] = value
            #expect(board.parallelism == expected)
            #expect(Workspace(storage: fixture.store, preferences: prefs).parallelism == expected)
        }
    }

    @Test func parallelTransfersAndSerialLimit() async throws {
        let fixture = try Fixture()
        let board = try makeWorkspace(fixture)
        defer { board.clearRecent() }
        var jobs: [Session] = []
        for n in 1...3 {
            let destination = fixture.root.appending(path: "result-\(n)")
            try fixture.manager.createDirectory(at: destination, withIntermediateDirectories: false)
            try Data([12]).write(to: destination.appending(path: "file\(n)"))
            board.prepare([try fixture.file("file\(n)")])
            let session = board.current
            session.chooseTarget([destination])
            try await wait { session.canStart }
            jobs.append(session)
            board.start(session)
            try await wait { session.state == .queued || session.conflictName != nil }
        }
        try await wait { board.active.count == 2 && jobs[0].conflictName != nil && jobs[1].conflictName != nil }
        #expect(jobs[2].state == .queued)
        board.parallelism = 1
        jobs[0].resolve(.skip)
        try await wait { jobs[0].state == .finished }
        #expect(board.active.count == 1 && jobs[2].state == .queued)
        board.pauseAll()
        try await wait { board.active.isEmpty }
        #expect(jobs[1].state == .paused && jobs[2].state == .paused)
        board.parallelism = 2
        board.resumeAll()
        try await wait { jobs[1].conflictName != nil && jobs[2].conflictName != nil }
        jobs[1].resolve(.overwrite)
        jobs[2].resolve(.keep)
        try await wait { board.history.count == 3 }
        #expect(board.active.isEmpty && jobs[1].progress.complete == 1 && jobs[2].progress.complete == 1)
    }

    @Test func pendingMoveSurvivesReopeningAndNeedsConfirmation() async throws {
        let fx = try Fixture()
        let file = try fx.file("sample")
        let board = try makeWorkspace(fx)
        defer { board.clearRecent() }
        let session = board.current
        session.append([file])
        session.chooseTarget([fx.target])
        session.move = true
        try await wait { session.canStart }
        board.start(session)
        try await wait { session.state == .finished }
        #expect(session.progress.moveState == .pending && fx.manager.fileExists(atPath: file.path))
        let reopened = try makeWorkspace(fx)
        let record = try #require(reopened.history.first)
        reopened.review(record)
        #expect(reopened.current.move && reopened.current.progress.moveState == .pending)
        reopened.finishMove(reopened.current, remove: true)
        try await wait { !reopened.busy }
        #expect(reopened.current.progress.moveState == .moved)
        #expect(!fx.manager.fileExists(atPath: file.path))
        #expect(try Data(contentsOf: fx.target.appending(path: "sample")) == Data(repeating: 35, count: 5))
    }
}

extension QueueTests {
    @Test func twoIndependentWritersActuallyMakeProgress() async throws {
        let fx = try Fixture()
        let board = try makeWorkspace(fx)
        defer { board.clearRecent() }
        var jobs: [Session] = []
        for n in 1...2 {
            let folder = fx.root.appending(path: "album-\(n)")
            try fx.manager.createDirectory(at: folder, withIntermediateDirectories: false)
            let source = try fx.file("video-\(n)", CopyWorker.blockSize * 3)
            board.prepare([source])
            let s = board.current
            s.limitMiB = 10
            s.chooseTarget([folder])
            try await wait { s.canStart }
            jobs.append(s)
            board.start(s)
        }
        try await wait { board.active.count == 2 && jobs.allSatisfy { $0.progress.written > 0 } }
        board.pause(jobs[0])
        try await wait { jobs[0].state == .paused && jobs[1].state == .finished }
        board.start(jobs[0])
        try await wait { jobs[0].state == .finished }
        #expect(jobs[0].progress.reused > 0)
        #expect(board.history.count == 2)
    }
}

extension QueueTests {
    @Test(arguments: [false, true]) func cancelAndRepeat(move: Bool) async throws {
        let fx = try Fixture()
        let file = try fx.file("clip.mov", Int(CopyWorker.blockSize) * 3)
        let board = try makeWorkspace(fx)
        let s = board.current
        s.move = move
        s.verification = .size
        s.limitMiB = 10
        s.keepPermissions = true
        s.collision = .keep
        s.append([file])
        s.chooseTarget([fx.target])
        try await wait { s.canStart }
        board.start(s)
        try await wait { s.state == .running && s.progress.written > 0 }
        board.cancelTransfer(s, removingPartials: true)
        try await wait { !board.busy && !board.history.isEmpty }
        #expect(try fx.files.isEmpty)
        #expect(fx.manager.fileExists(atPath: file.path))
        #expect(board.history.first?.result.endedEarly == true)
        board.repeatTask(s)
        let draft = board.current
        try await wait { draft.canStart }
        #expect(draft.id != s.id && draft.pinned == nil && draft.state == .draft)
        #expect(draft.move == move && draft.verification == .size && draft.keepPermissions)
        #expect(draft.collision == .keep && draft.limitMiB == 10 && !draft.allowDirect)
        #expect(draft.sources == [file])
        let chosen = try #require(draft.destination)
        #expect(chosen.path == s.destination?.path)
        #expect(try FileID(Disk.info(chosen)) == FileID(Disk.info(fx.target)))
        #expect(try chosen.path == Disk.canonical(fx.target).path)
    }

    @Test(arguments: [false, true]) func pauseResumeBothModes(move: Bool) async throws {
        let fx = try Fixture()
        let file = try fx.file("movie", Int(CopyWorker.blockSize) * 2)
        let board = try makeWorkspace(fx)
        let s = board.current
        s.move = move
        s.limitMiB = 10
        s.append([file])
        s.chooseTarget([fx.target])
        try await wait { s.canStart }
        board.start(s)
        try await wait { s.state == .running && s.progress.written > 0 }
        board.pause(s)
        try await wait { s.state == .paused && !board.busy }
        board.start(s)
        try await wait { s.state == .finished }
        #expect(s.progress.reused >= CopyWorker.blockSize)
        #expect(try Data(contentsOf: fx.target.appending(path: "movie")) == Data(contentsOf: file))
        #expect(s.progress.moveState == (move ? .pending : nil))
    }
}

extension QueueTests {
    @Test func newDraftAndCancellationRequest() throws {
        let fx = try Fixture()
        let board = try makeWorkspace(fx)
        let first = board.current
        first.move = true
        board.prepare()
        let second = board.current
        #expect(second !== first && !second.move)
        #expect(board.sessions.count == 2)
        board.receiveService([try fx.file()])
        #expect(board.current === second && board.sessions.count == 2)
        board.requestCancellation(first)
        #expect(board.current === second && !first.showDiscard)
        first.state = .running
        board.requestCancellation(first)
        #expect(board.current === first && first.showDiscard && first.state == .running)
    }
}
