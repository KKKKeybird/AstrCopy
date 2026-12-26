import SwiftUI

/// Some menu-bar configurations expose a status button but decline a
/// popover anchored to it. Keep the same controls reachable on that screen.
@MainActor
final class SummaryPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init(view: MenuBarView) {
        super
            .init(
                contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "AstrCopy 任务摘要"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        let host = NSHostingView(rootView: view.background(.regularMaterial, in: .rect(cornerRadius: 16)))
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
    }

    func position(at button: NSStatusBarButton) {
        guard let screen = button.window?.screen ?? NSScreen.main, let contentView else { return }
        let anchor = button.window?.convertToScreen(button.convert(button.bounds, to: nil))
        let size = contentView.fittingSize
        let frame = Self.placement(size: size, visible: screen.visibleFrame, anchor: anchor)
        setFrame(frame, display: true)
    }

    static func placement(size: NSSize, visible: NSRect, anchor: NSRect?) -> NSRect {
        let center = anchor?.midX ?? visible.maxX
        let x = min(visible.maxX - size.width - 6, max(visible.minX + 6, center - size.width / 2))
        return NSRect(x: x.rounded(), y: visible.maxY - size.height - 5, width: size.width, height: size.height)
    }

    override func cancelOperation(_ sender: Any?) { orderOut(nil) }

    override func resignKey() {
        super.resignKey()
        Task { @MainActor [weak self] in
            if let self, !self.isKeyWindow && self.isVisible { self.orderOut(nil) }
        }
    }
}
