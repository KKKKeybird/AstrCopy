import SwiftUI

@MainActor
final class WorkspaceController: NSSplitViewController, NSToolbarDelegate {
    private let board: Workspace
    private static let create = NSToolbarItem.Identifier("AstrCopy.New")
    private static let settings = NSToolbarItem.Identifier("AstrCopy.Settings")

    init(board: Workspace) {
        self.board = board
        super.init(nibName: nil, bundle: nil)
        let sidebar = NSSplitViewItem(
            sidebarWithViewController: NSHostingController(rootView: TaskSidebar(board: board)))
        sidebar.minimumThickness = 200
        sidebar.maximumThickness = 340
        sidebar.preferredThicknessFraction = 0.26
        sidebar.canCollapse = true
        let detail = NSSplitViewItem(viewController: NSHostingController(rootView: WorkspaceView(board: board)))
        detail.minimumThickness = 570
        addSplitViewItem(sidebar)
        addSplitViewItem(detail)
        board.revealSidebar = { [weak sidebar] in sidebar?.isCollapsed = false }
    }

    required init?(coder: NSCoder) { fatalError("Programmatic workspace") }

    func configure(_ window: NSWindow) {
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "AstrCopy"
        let toolbar = NSToolbar(identifier: "AstrCopy.Workspace")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        window.contentMinSize = NSSize(width: 600, height: 510)
        window.setContentSize(NSSize(width: 940, height: 620))
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.create, Self.settings]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard id == Self.create || id == Self.settings else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = id == Self.create ? "新建任务" : "设置…"
        item.toolTip = id == Self.create ? "新建任务 (⌘N)" : "设置 (⌘,)"
        item.image = NSImage(
            systemSymbolName: id == Self.create ? "plus" : "gearshape", accessibilityDescription: item.label)
        item.target = self
        item.action = id == Self.create ? #selector(createTask) : #selector(settings)
        return item
    }
    @objc private func createTask() { board.prepare() }
    @objc private func settings() { board.openSettings?(.general) }
}
