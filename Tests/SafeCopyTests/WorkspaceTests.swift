import AppKit
import Foundation
import Testing

@testable import SafeCopy

@MainActor
struct WorkspaceTests {
    @Test func finderInput() throws {
        let fx = try Fixture()
        let files = [try fx.file("甲"), try fx.file("乙")]
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(board.writeObjects(files as [NSURL]))
        #expect(AppDelegate.readFiles(board).map(\.path) == files.map(\.path))
        board.clearContents()
        board.setString("not a file", forType: .string)
        #expect(AppDelegate.readFiles(board).isEmpty)
    }

    @Test func dropDoesNotStart() async throws {
        let fx = try Fixture()
        let item = try fx.file()
        let session = Session()
        session.append([item, item])
        #expect(session.sources.count == 1)
        session.chooseTarget([fx.target])
        while session.checkingDestination { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.canStart, "\(session.notice ?? "")")
        let picked = session.destination
        session.chooseTarget([item])
        while session.checkingDestination { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.destination == picked)
        #expect(session.notice != nil)
        session.chooseTarget([fx.source, fx.target])
        #expect(session.destination == picked)
        #expect(session.state == .draft && session.pinned == nil)
        #expect(try fx.files.isEmpty)
    }
}
