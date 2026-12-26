import SwiftUI

@MainActor
final class MenuBarController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let board: Workspace
    private var panel: SummaryPanel?

    init(board: Workspace) {
        self.board = board
        super.init()
        item.autosaveName = "SafeCopy.Status"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.setAccessibilityLabel("AstrCopy 任务摘要")
        popover.behavior = .transient
        popover.animates = false
        let host = NSHostingController(rootView: summaryView())
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        refresh()
    }

    private func summaryView() -> MenuBarView {
        MenuBarView(
            board: board,
            open: { [weak board] in
                board?.sidebarVisible = true
                board?.showWindow?()
            }, quit: { NSApp.terminate(nil) })
    }

    private func refresh() {
        let summary = withObservationTracking {
            MenuBarSummary(board: board)
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        let icon = NSImage(systemSymbolName: summary.icon, accessibilityDescription: "AstrCopy")
        icon?.isTemplate = true
        item.button?.image = icon
        if let panel, panel.isVisible, let button = item.button { panel.position(at: button) }
        item.button?.toolTip = "AstrCopy · " + summary.caption
    }

    @objc func toggle() {
        guard let button = item.button else { return }
        if popover.isShown || panel?.isVisible == true {
            close()
            return
        }
        if let content = popover.contentViewController?.view {
            popover.contentSize = content.fittingSize
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown {
            popover.contentViewController?.view.window?.makeKey()
        } else {
            let fallback = panel ?? SummaryPanel(view: summaryView())
            panel = fallback
            fallback.position(at: button)
            fallback.makeKeyAndOrderFront(nil)
        }
    }

    func close() {
        panel?.orderOut(nil)
        if popover.isShown { popover.performClose(nil) }
    }
}
