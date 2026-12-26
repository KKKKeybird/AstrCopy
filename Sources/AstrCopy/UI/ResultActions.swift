import SwiftUI

struct ResultActions: View {
    let row: ResultRow

    var body: some View {
        if let target = row.target {
            Button("在 Finder 中显示目标文件") { reveal(target) }
        }
        Button("在 Finder 中显示来源") { reveal(row.source) }
        if let checksum = row.sha256 {
            Divider()
            Button("复制 SHA-256") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(checksum, forType: .string)
            }
        }
    }

    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path, directoryHint: .notDirectory)])
    }
}
