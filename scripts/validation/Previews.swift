import AppKit
import SwiftUI

// Off-screen rendering of the app views using sample state only.
@MainActor
final class PreviewWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }

    // Keep the complete expanded form visible on smaller host displays.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@main @MainActor
struct Previews {
    static func main() throws {
        let environment = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        let prefs = UserDefaults(suiteName: "demo." + UUID().uuidString)!
        let store = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        let sample = ["海岸航拍.mov", "日落延时.mov", "封面.dng"]
        let files = sample.map { URL(filePath: "/Volumes/飞牛 NAS/摄影/海边/" + $0, directoryHint: .notDirectory) }
        let dest = URL(filePath: "/Volumes/旅行 SSD/2026/海边", directoryHint: .isDirectory)
        let job = Transfer(id: UUID(), sources: files, destination: dest)
        try job.save(in: store)
        let other = Transfer(
            id: UUID(), sources: [URL(filePath: "/Volumes/资料/照片归档", directoryHint: .isDirectory)],
            destination: URL(filePath: "/Volumes/备份盘/图库", directoryHint: .isDirectory))
        try other.save(in: store)
        let previous = Transfer(
            id: UUID(), sources: [URL(filePath: "/Volumes/相机/城市夜景.mov", directoryHint: .notDirectory)],
            destination: URL(filePath: "/Volumes/资料/视频", directoryHint: .isDirectory))
        try FinishedTransfer(
            job: previous, result: ProgressInfo(written: 870_000_000, verified: 870_000_000),
            date: Date(timeIntervalSince1970: 1_798_243_200)
        )
        .save(in: store)
        let board = Workspace(storage: store, preferences: prefs)
        let session = board.sessions[0]
        let second = board.sessions[1]
        second.progress.total = 100_000_000
        second.progress.written = 60_000_000
        second.progress.verified = 53_000_000
        session.state = .draft
        session.notice = nil
        session.pinned = nil
        board.current = session
        session.sourceBytes = 2_400_000_000
        session.fileCount = sample.count
        session.sizes = Dictionary(
            uniqueKeysWithValues: zip(files, [1_600_000_000, 760_000_000, 40_000_000] as [Int64]))
        session.space = 418_000_000_000
        session.expanded = false
        let window = PreviewWindow(
            contentRect: NSRect(x: 0, y: 0, width: 940, height: 590),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "AstrCopy"
        let controller = WorkspaceController(board: board)
        window.contentViewController = controller
        controller.configure(window)
        // Offscreen caches do not include the compositor-backed sidebar.
        controller.splitViewItems.first?.isCollapsed = true
        window.setContentSize(NSSize(width: 740, height: 620))
        window.setFrameOrigin(NSPoint(x: -4000, y: 0))
        window.orderBack(nil)
        window.layoutIfNeeded()
        func render(_ name: String, in target: NSWindow? = nil) throws {
            let window = target ?? window
            let view = window.contentView!.superview ?? window.contentView!
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
            window.layoutIfNeeded()
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw CopyIssue("missing bitmap")
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                throw CopyIssue("missing PNG")
            }
            try data.write(to: environment.appending(path: name + ".png"))
        }
        try render("prepare")
        session.sources = [files[0]]
        session.destination = nil
        session.space = nil
        session.sourceBytes = 1_600_000_000
        session.fileCount = 1
        try render("single")
        let online = URL(
            filePath: "/Users/Example/Library/CloudStorage/Drive/海岸航拍.mov", directoryHint: .notDirectory)
        let cloudTarget = URL(
            filePath: "/Users/Example/Library/Mobile Documents/com~apple~CloudDocs/旅行", directoryHint: .isDirectory)
        let cloud = Session(Transfer(id: UUID(), sources: [online], destination: cloudTarget))
        cloud.pinned = nil
        cloud.notice = nil
        cloud.state = .draft
        cloud.cloudFiles = 1
        cloud.sourceBytes = 1_600_000_000
        cloud.fileCount = 1
        cloud.chosenTarget = Endpoint(
            root: FileID(stat()), volume: nil, share: nil, network: false, removable: false,
            birth: .init(seconds: 0, nanos: 0), cloud: .iCloud)
        cloud.space = 90_000_000_000
        board.current = cloud
        try render("cloud")
        board.current = session
        session.expanded = true
        window.setContentSize(NSSize(width: 740, height: 1000))
        try render("options")
        window.setContentSize(NSSize(width: 740, height: 620))
        session.sources = files
        session.destination = dest
        session.sourceBytes = 2_400_000_000
        session.fileCount = 3
        session.space = 418_000_000_000
        session.expanded = false
        session.move = true
        session.collision = .newer
        try render("move")
        session.move = false
        session.collision = .ask
        session.pinned = job
        session.state = .running
        session.progress.stage = "正在复制"
        session.progress.path = session.sources[0].path
        session.progress.currentBytes = 1_480_000_000
        session.progress.currentSize = 1_600_000_000
        session.progress.total = 2_400_000_000
        session.progress.count = 3
        session.progress.reused = 800_000_000
        session.progress.written = 680_000_000
        session.progress.speed = 84_000_000
        session.progress.remaining = 1.5
        session.samples = (0..<64)
            .map { i in
                let x = Double(i)
                let speed = 85_000_000 + 2_000_000 * sin(x / 5) + 6_000_000 * sin(x / 2) - (i < 4 ? 12_000_000 : 0)
                return SpeedSample(time: x / 3, speed: speed)
            }
        window.appearance = NSAppearance(named: .darkAqua)
        try render("progress")
        let menu = MenuBarView(board: board, open: {}, quit: {})
        let menuHost = NSHostingView(rootView: menu.background(.background))
        let panel = PreviewWindow(
            contentRect: NSRect(origin: .zero, size: menuHost.fittingSize),
            styleMask: [.borderless], backing: .buffered, defer: false)
        panel.contentView = menuHost
        panel.layoutIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        panel.displayIfNeeded()
        guard let snapshot = menuHost.bitmapImageRepForCachingDisplay(in: menuHost.bounds) else {
            throw CopyIssue("missing summary bitmap")
        }
        menuHost.cacheDisplay(in: menuHost.bounds, to: snapshot)
        try snapshot.representation(using: .png, properties: [:])?
            .write(to: environment.appending(path: "menu.png"))
        window.appearance = NSAppearance(named: .aqua)
        var example = stat()
        example.st_size = 760_000_000
        example.st_mtimespec.tv_sec = 1_796_800_000
        let input = Fingerprint(example)
        example.st_size = 586_000_000
        example.st_mtimespec.tv_sec = 1_796_600_000
        session.conflict = Conflict(
            name: sample[1], folder: false, source: input, target: Fingerprint(example), canMerge: false,
            canReplace: true)
        session.progress.speed = 0
        session.progress.currentBytes = 0
        session.progress.written = 800_000_000
        session.progress.verified = 1_600_000_000
        session.progress.complete = 1
        session.progress.recent = [
            ResultRow(
                id: 1, source: files[0].path, target: dest.appending(component: sample[0]).path,
                size: 1_600_000_000, status: .copied, message: "SHA-256 一致", action: .added)
        ]
        try render("conflict")
        let settings = SettingsController(board: board)
        let preferences = PreviewWindow(contentViewController: settings)
        preferences.styleMask = [.titled, .closable]
        preferences.title = "AstrCopy 设置"
        preferences.setContentSize(NSSize(width: 540, height: 424))
        preferences.setFrameOrigin(NSPoint(x: -4000, y: 0))
        preferences.orderBack(nil)
        for page in [SettingsPage.general, .transfers, .finder, .data] {
            settings.select(page)
            try render("settings-" + page.symbol, in: preferences)
        }
        let db = try Journal(job.url(in: store, suffix: ".sqlite"))
        for i in 0...2 {
            let name = sample[i]
            try db.record(
                ResultRow(
                    id: Int64(i + 1), source: files[i].path, target: dest.appending(component: name).path,
                    size: session.sizes[files[i]]!, status: i == 2 ? .skipped : .copied,
                    message: ["SHA-256 一致", "已覆盖，旧版保存在同目录", "已跳过重名项目 · 大小相同"][i],
                    action: [.added, .replaced, .skipped][i], verification: .standard))
        }
        let report = ReportView(job: job, storage: store, counts: ["新增": 1, "覆盖": 1, "跳过": 1], filter: nil)
        let detail = PreviewWindow(contentViewController: NSHostingController(rootView: report))
        detail.title = "AstrCopy"
        detail.setContentSize(NSSize(width: 720, height: 480))
        detail.setFrameOrigin(NSPoint(x: -4000, y: 0))
        detail.orderBack(nil)
        try render("log", in: detail)
    }
}
