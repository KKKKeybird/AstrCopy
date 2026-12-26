import Foundation
import Testing

@testable import AstrCopy

struct TransferOptionsTests {
    @Test(arguments: Verification.allCases)
    func moveUsesChosenMode(_ mode: Verification) async throws {
        let fx = try Fixture()
        let src = try fx.file()
        var job = fx.job([src])
        job.move = true
        job.verification = mode
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.moveState == .pending)
        #expect(result.verified == (mode.readsContent ? 5 : 0))
        #expect(fx.manager.fileExists(atPath: src.path))
        let saved = try #require(FinishedTransfer.history(in: fx.store).first)
        #expect(saved.job.verificationMode == mode)
        #expect(saved.job.strict == (mode == .strict))
        let moved = try await MoveFinalizer.finish(saved.job, storage: fx.store, remove: true)
        #expect(moved.moveState == .moved)
        let rows = try await Results.load(saved.job, storage: fx.store, status: nil, after: 0)
        let first = try #require(rows.first)
        #expect(first.sourceRemoved == true)
        #expect(first.status == mode.status)
        #expect(first.action == .added)
        #expect((first.sha256 != nil) == mode.readsContent)
        #expect(!fx.manager.fileExists(atPath: src.path))
    }

    @Test(arguments: [Verification.unchecked, .size])
    func lightMoveRejectsReplacedDestination(_ mode: Verification) async throws {
        let fx = try Fixture()
        let src = try fx.file()
        var job = fx.job([src])
        job.move = true
        job.verification = mode
        _ = try await CopyWorker.run(job, storage: fx.store)
        let dst = fx.target.appending(path: src.lastPathComponent)
        try Data(repeating: 1, count: 5).write(to: dst, options: .atomic)
        await #expect(throws: CopyIssue.self) {
            try await MoveFinalizer.finish(job, storage: fx.store, remove: true)
        }
        #expect(fx.manager.fileExists(atPath: src.path))
    }

    @Test func selectableMetadata() async throws {
        let fx = try Fixture()
        let src = try fx.file()
        try Disk.check(chmod(src.path, 0o754))
        let attr = "user.astrcopy.optional"
        try Disk.check(setxattr(src.path, attr, "test", 4, 0, 0))
        try Disk.check(setxattr(src.path, "com.apple.ResourceFork", "abcd", 4, 0, 0))
        try fx.manager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: src.path)
        var job = fx.job([src])
        job.keepPermissions = true
        job.keepXattrs = false
        job.keepDate = false
        let info = try await CopyWorker.run(job, storage: fx.store)
        #expect(info.complete == 1, "\(info.messages)")
        let target = fx.target.appending(path: src.lastPathComponent)
        #expect(try Disk.info(target).st_mode & 0o777 == 0o754)
        #expect(try Disk.info(target).st_mtimespec.tv_sec != 1_000_000_000)
        #expect(getxattr(target.path, attr, nil, 0, 0, 0) == -1)
        #expect(getxattr(target.path, "com.apple.ResourceFork", nil, 0, 0, 0) == 4)
    }

    @Test func reportOutcomesAndSearch() async throws {
        let fx = try Fixture()
        let files = try ["新建", "同名", "替换", "跳过"].map { try fx.file($0) }
        for name in ["同名", "替换", "跳过"] { try Data([0]).write(to: fx.target.appending(path: name)) }
        var job = fx.job(files)
        job.verification = .size
        let info = try await CopyWorker.run(
            job, storage: fx.store,
            ask: { item in
                switch item.name {
                case "同名": .keep
                case "替换": .overwrite
                default: .skip
                }
            })
        #expect(info.skipped == 1 && info.complete == 3)
        let rows = try await Results.load(job, storage: fx.store, status: nil, after: 0)
        #expect(Set(rows.map(\.finalAction)) == [.added, .renamed, .replaced, .skipped])
        let filtered = try await Results.load(
            job, storage: fx.store, status: .sizeOnly, after: 0, action: .renamed, search: "同名 2")
        #expect(filtered.count == 1)
        #expect(rows.allSatisfy { $0.sha256 == nil && $0.completedAt != nil })
        let output = fx.root.appending(path: "report.json")
        try await Results.export(job, storage: fx.store, to: output)
        let entries = try JSONDecoder().decode([ResultRow].self, from: Data(contentsOf: output))
        #expect(entries.map(\.action) == rows.map(\.action))
    }

    @Test @MainActor func settingsPersistAndRespectExistingDrafts() throws {
        let fx = try Fixture()
        let key = "AstrCopy.test." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let model = Workspace(storage: fx.store, preferences: prefs)
        model.defaults.moveVerification = .size
        model.defaults.keepPermissions = true
        model.defaults.keepXattrs = false
        #expect(model.current.moveVerification == .size)
        model.receiveService([try fx.file()])
        model.defaults.moveVerification = .unchecked
        #expect(model.current.moveVerification == .size)
        let loaded = Workspace(storage: fx.store, preferences: prefs)
        #expect(loaded.current.moveVerification == .unchecked)
        #expect(loaded.current.keepPermissions && !loaded.current.keepXattrs)
        #expect(loaded.lastServiceUse != nil)
    }
}

extension TransferOptionsTests {
    @Test func archiveInterrupted() async throws {
        let fx = try Fixture()
        let large = try fx.file("large", Int(CopyWorker.blockSize) * 2)
        let files = [try fx.file("first"), large, try fx.file("last")]
        let job = fx.job(files)
        try await fx.interrupt(job)
        let task = try #require(Transfer.pending(in: fx.store).first)
        try await Cleanup.discard(task, storage: fx.store, includingPartials: true, archive: true)
        let log = try #require(FinishedTransfer.history(in: fx.store).first)
        #expect(log.result.endedEarly == true)
        #expect(log.result.actionCounts?["忽略"] == 2)
        let rows = try await Results.load(task, storage: fx.store, status: nil, after: 0, action: .ignored)
        #expect(rows.count == 2)
        #expect(Transfer.pending(in: fx.store).isEmpty)
    }
}

extension TransferOptionsTests {
    @Test func skippedFolderAndIgnoredChildrenAreDistinct() async throws {
        let fx = try Fixture()
        _ = try fx.file("inside.jpg")
        try fx.manager.createDirectory(
            at: fx.target.appending(path: fx.source.lastPathComponent), withIntermediateDirectories: true)
        var job = fx.job([fx.source])
        job.collision = .skip
        job.move = true
        let result = try await CopyWorker.run(job, storage: fx.store)
        #expect(result.moveState == .retained)
        let rows = try await Results.load(job, storage: fx.store, status: nil, after: 0)
        #expect(rows.map(\.finalAction) == [.skipped, .ignored])
        #expect(rows.last?.message == "已跳过所在文件夹")
        #expect(result.actionCounts?["忽略"] == 1)
    }

    @Test func filteredLogCrossesPageBoundaries() async throws {
        let fx = try Fixture()
        let job = fx.job([fx.source])
        try fx.manager.createDirectory(at: fx.store, withIntermediateDirectories: true)
        let db = try Journal(job.url(in: fx.store, suffix: ".sqlite"))
        try db.exec("BEGIN")
        for i in 1...400 {
            let skipped = i.isMultiple(of: 3)
            try db.record(
                ResultRow(
                    id: Int64(i), source: "/test/Clip-\(i).mov", target: nil, size: 0,
                    status: skipped ? .skipped : .copied, message: skipped ? "大小相同" : "SHA-256 一致",
                    action: skipped ? .skipped : .added))
        }
        try db.exec("COMMIT")
        let first = try await Results.load(
            job, storage: fx.store, status: nil, after: 0, action: .skipped, search: "clip")
        let last = try await Results.load(
            job, storage: fx.store, status: nil, after: first[99].id, action: .skipped, search: "clip")
        #expect(first.count == 101 && last.count == 33)
        #expect(last.first?.id == first.last?.id)
        #expect(last.last?.id == 399)
        let output = fx.root.appending(path: "matches.json")
        try await Results.export(
            job, storage: fx.store, to: output, filter: .init(action: .skipped, search: "clip"))
        let exported = try JSONDecoder().decode([ResultRow].self, from: Data(contentsOf: output))
        #expect(exported.count == 133)
        #expect(exported.allSatisfy { $0.finalAction == .skipped })
        let empty = fx.root.appending(path: "empty.json")
        try await Results.export(job, storage: fx.store, to: empty, filter: .init(search: "missing"))
        #expect(try JSONDecoder().decode([ResultRow].self, from: Data(contentsOf: empty)).isEmpty)
    }
}
