import AppKit
import Foundation
import Testing

@testable import AstrCopy

@MainActor
struct MenuBarTests {
    @Test func draftsStayOutOfMenuAndFailuresTakePriority() throws {
        let fx = try Fixture()
        let board = Workspace(storage: fx.store)
        #expect(MenuBarSummary(board: board).sessions.isEmpty)
        let running = board.current
        running.state = .running
        running.progress.total = 100
        running.progress.written = 75
        running.progress.verified = 25
        board.prepare()
        let queued = board.current
        queued.state = .queued
        board.prepare()
        let failed = board.current
        failed.state = .failed
        let summary = MenuBarSummary(board: board)
        #expect(summary.sessions.map(\.id) == [failed.id, running.id, queued.id])
        #expect(summary.sessions[1].progress.fraction == 0.5)
        #expect(summary.running == 1 && summary.queued == 1 && summary.attention == 1)
        failed.state = .paused
        #expect(MenuBarSummary(board: board).attention == 0)
        running.state = .finished
        #expect(MenuBarSummary(board: board).running == 0)
    }

    @Test func historyRequiresExplicitMoveConfirmation() throws {
        let fx = try Fixture()
        try fx.manager.createDirectory(at: fx.store, withIntermediateDirectories: true)
        let old = fx.job([try fx.file("previous")])
        var info = ProgressInfo()
        info.moveState = .pending
        try FinishedTransfer(job: old, result: info, date: .distantPast).save(in: fx.store)
        let newer = fx.job([try fx.file("new")])
        try FinishedTransfer(job: newer, result: ProgressInfo(), date: .now).save(in: fx.store)
        let board = Workspace(storage: fx.store)
        let summary = MenuBarSummary(board: board)
        #expect(summary.attention == 1 && summary.recent.first?.id == old.id)
        #expect(summary.sessions.isEmpty && board.current.state == .draft)
    }

    @Test func appDoesNotTerminateWhenMainWindowCloses() {
        let delegate = AppDelegate()
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }
}

extension MenuBarTests {
    @Test func panelFitsScreenAtBothEdges() {
        let screen = NSRect(x: -1920, y: 50, width: 1920, height: 998)
        for x in [-1950.0, -850.0, 40.0] {
            let rect = SummaryPanel.placement(
                size: NSSize(width: 352, height: 285), visible: screen,
                anchor: NSRect(x: x, y: 1048, width: 22, height: 28))
            #expect(screen.contains(rect))
            #expect(rect.maxY == screen.maxY - 5)
        }
    }
}

extension MenuBarTests {
    @Test func fallbackRendersIdleAndRunningSummaries() throws {
        _ = NSApplication.shared
        let fixture = try Fixture()
        let board = Workspace(storage: fixture.store)
        let view = MenuBarView(board: board, open: {}, quit: {})
        let idle = SummaryPanel(view: view)
        let empty = try #require(idle.contentView).fittingSize
        #expect(empty.width == 352 && empty.height >= 120)
        board.current.state = .running
        board.current.progress.total = 1024
        board.current.progress.written = 512
        board.prepare()
        board.current.state = .paused
        let active = SummaryPanel(view: view)
        let expanded = try #require(active.contentView).fittingSize
        #expect(expanded.width == empty.width && expanded.height > empty.height)
        #expect(!active.isVisible && active.canBecomeKey)
    }
}
