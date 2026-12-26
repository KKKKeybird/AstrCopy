import AppKit
import SwiftUI

// Off-screen rendering of the app views using sample state only.
@MainActor
final class PreviewWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

@main @MainActor
struct Previews {
    static func main() throws {
        let environment = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        let prefs = UserDefaults(suiteName: "demo." + UUID().uuidString)!
        let board = Workspace(
            storage: URL.temporaryDirectory.appending(path: UUID().uuidString), preferences: prefs)
        let sample = ["海岸航拍.mov", "日落延时.mov", "封面.dng"]
        let files = sample.map { URL(filePath: "/Volumes/飞牛 NAS/摄影/海边/" + $0, directoryHint: .notDirectory) }
        let dest = URL(filePath: "/Volumes/旅行 SSD/2026/海边", directoryHint: .isDirectory)
        let session = Session(Transfer(id: UUID(), sources: files, destination: dest))
        session.state = .draft
        session.notice = nil
        session.pinned = nil
        board.current = session
        session.sourceBytes = 2_400_000_000
        session.fileCount = sample.count
        session.sizes = Dictionary(
            uniqueKeysWithValues: zip(files, [1_600_000_000, 760_000_000, 40_000_000] as [Int64]))
        session.space = 418_000_000_000
        session.expanded = true
        let window = PreviewWindow(
            contentRect: NSRect(x: 0, y: 0, width: 688, height: 536),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "SafeCopy"
        let host = NSHostingView(rootView: WorkspaceView(board: board))
        window.contentView = host
        window.setContentSize(NSSize(width: 688, height: 536))
        window.layoutIfNeeded()
        let view = host.superview ?? host
        func render(_ name: String) throws {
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
    }
}
