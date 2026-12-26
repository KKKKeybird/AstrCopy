import SwiftUI

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var status: MenuBarController?
    private let board = Workspace()
    private var window: NSWindow?

    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        application.servicesProvider = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        status = MenuBarController(board: board)
        installMenus()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didMount), name: NSWorkspace.didMountNotification, object: nil)
        board.badge = { NSApp.dockTile.badgeLabel = $0 }
        board.showWindow = { [weak self] in self?.show() }
        board.notifyConflict = { [weak self] in
            if self?.window?.isVisible == true { self?.show() }
        }
        board.hideWindow = { [weak self] in self?.background() }
        show()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        board.beginShutdown()
        guard board.busy else { return .terminateNow }
        Task {
            // A disconnected volume can hold an OS read indefinitely. Bound
            // graceful shutdown; durable checkpoints also handle sudden exit.
            for _ in 0..<40 {
                if !board.busy { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        board.prepare(urls)
    }

    @objc(prepareCopy:userData:error:)
    func prepareCopy(
        _ pasteboard: NSPasteboard, userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = Self.readFiles(pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "请在 Finder 中选择要复制的文件或文件夹。"
            return
        }
        board.prepare(urls)
    }

    static func readFiles(_ pasteboard: NSPasteboard) -> [URL] {
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL],
            !urls.isEmpty
        {
            return urls
        }
        let legacy = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        let paths = pasteboard.propertyList(forType: legacy) as? [String] ?? []
        return paths.filter { $0.hasPrefix("/") }.map { URL(filePath: $0) }
    }

    @objc private func didMount() { board.checkWaiting() }

    @objc private func newTask() { board.prepare() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        background()
        return false
    }

    private func background() {
        window?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    private func show() {
        status?.close()
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        if window == nil {
            let host = NSHostingController(rootView: WorkspaceView(board: board))
            let main = NSWindow(contentViewController: host)
            main.delegate = self
            main.title = "AstrCopy"
            main.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            main.isReleasedWhenClosed = false
            main.setContentSize(NSSize(width: 940, height: 590))
            main.contentMinSize = NSSize(width: 640, height: 535)
            main.center()
            main.setFrameAutosaveName("SafeCopy.Workspace")
            window = main
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let create = menu.addItem(withTitle: "新建任务", action: #selector(newTask), keyEquivalent: "")
        create.target = self
        let items = board.sessions.filter { $0.state != .finished && $0.state != .draft }
        if !items.isEmpty { menu.addItem(.separator()) }
        for session in items {
            let percent = session.progress.fraction.formatted(.percent)
            let title = session.title + " · " + session.stateTitle + " " + percent
            let item = menu.addItem(withTitle: title, action: #selector(openDockTask(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = session.id
        }
        return menu
    }

    @objc private func openDockTask(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let match = board.sessions.first(where: { $0.id == id })
        else { return }
        board.current = match
        board.sidebarVisible = true
        show()
    }

    private func installMenus() {
        let root = NSMenu()
        func menu(_ label: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: label)
            item.submenu = menu
            root.addItem(item)
            return menu
        }

        let app = menu("AstrCopy")
        app.addItem(
            withTitle: "关于 AstrCopy", action: #selector(NSApp.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 AstrCopy", action: #selector(NSApp.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 AstrCopy", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        let file = menu("文件")
        file.addItem(withTitle: "新建任务", action: #selector(newTask), keyEquivalent: "n").target = self
        file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("编辑")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windows = menu("窗口")
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "任务摘要", action: #selector(MenuBarController.toggle), keyEquivalent: "T").target =
            status
        NSApp.windowsMenu = windows
        NSApp.mainMenu = root
    }
}
