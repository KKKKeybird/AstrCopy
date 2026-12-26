import SwiftUI

enum SettingsPage: String, CaseIterable {
    case general = "通用"
    case transfers = "传输"
    case finder = "Finder"
    case data = "记录"
    case about = "关于"

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .transfers: "arrow.left.arrow.right"
        case .finder: "folder"
        case .data: "clock.arrow.circlepath"
        case .about: "info.circle"
        }
    }
}

@MainActor
final class SettingsController: NSTabViewController {
    init(board: Workspace) {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        for page in SettingsPage.allCases {
            let controller = NSHostingController(rootView: PreferencesView(board: board, page: page))
            controller.title = page.rawValue
            let tab = NSTabViewItem(viewController: controller)
            tab.label = page.rawValue
            tab.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: page.rawValue)
            if page == .finder,
                let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
            {
                tab.image = NSWorkspace.shared.icon(forFile: app.path)
            }
            addTabViewItem(tab)
        }
    }

    required init?(coder: NSCoder) { fatalError("Programmatic settings window") }

    func select(_ page: SettingsPage) {
        selectedTabViewItemIndex = SettingsPage.allCases.firstIndex(of: page) ?? 0
    }
}
