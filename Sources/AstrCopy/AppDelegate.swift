import SwiftUI

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var status: MenuBarController?
    private let board = Workspace()
    private var window: NSWindow?
    private var settingsWindow: NSWindow?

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
        board.openSettings = { [weak self] page in self?.showSettings(page) }
        board.playCompletion = { NSSound(named: "Glass")?.play() }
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
        board.receiveService(urls)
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

    @objc private func repeatTask() { board.repeatTask(board.current) }
    @objc private func newTask() { board.prepare() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        background()
        return false
    }

    private func background() {
        window?.orderOut(nil)
        if settingsWindow?.isVisible != true && !board.defaults.keepDock {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === settingsWindow,
            window?.isVisible != true, !board.defaults.keepDock
        {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    @objc private func settings() { showSettings(.general) }
    @objc private func finderSettings() { showSettings(.finder) }
    @objc private func about() { showSettings(.about) }
    @objc private func toggleSidebar() {
        (window?.contentViewController as? WorkspaceController)?.toggleSidebar(nil)
    }

    private func showSettings(_ page: SettingsPage) {
        status?.close()
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if settingsWindow == nil {
            let controller = SettingsController(board: board)
            let prefs = NSWindow(contentViewController: controller)
            prefs.styleMask = [.titled, .closable]
            prefs.isReleasedWhenClosed = false
            prefs.delegate = self
            prefs.title = "AstrCopy 设置"
            prefs.setContentSize(NSSize(width: 540, height: 424))
            prefs.center()
            settingsWindow = prefs
        }
        (settingsWindow?.contentViewController as? SettingsController)?.select(page)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func show() {
        status?.close()
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        if window == nil {
            let host = WorkspaceController(board: board)
            let main = NSWindow(contentViewController: host)
            main.delegate = self
            main.isReleasedWhenClosed = false
            host.configure(main)
            main.center()
            main.setFrameAutosaveName("SafeCopy.Workspace")
            window = main
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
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
        board.revealSidebar?()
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
            withTitle: "关于 AstrCopy", action: #selector(about), keyEquivalent: ""
        )
        .target = self
        app.addItem(.separator())
        app.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Finder 右键菜单…", action: #selector(finderSettings), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 AstrCopy", action: #selector(NSApp.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 AstrCopy", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        let file = menu("文件")
        file.addItem(withTitle: "新建任务", action: #selector(newTask), keyEquivalent: "n").target = self
        file.addItem(withTitle: "按原设置新建", action: #selector(repeatTask), keyEquivalent: "d").target = self
        file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("编辑")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let view = menu("显示")
        let side = view.addItem(withTitle: "切换侧边栏", action: #selector(toggleSidebar), keyEquivalent: "s")
        side.target = self
        side.keyEquivalentModifierMask = [.command, .control]
        let windows = menu("窗口")
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "任务摘要", action: #selector(MenuBarController.toggle), keyEquivalent: "T").target =
            status
        NSApp.windowsMenu = windows
        NSApp.mainMenu = root
    }
}
