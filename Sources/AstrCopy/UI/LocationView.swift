import SwiftUI

struct LocationView: View {
    let session: Session
    let board: Workspace

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("来源").foregroundStyle(.secondary)
                Image(systemName: "folder.fill").foregroundStyle(.blue)
                Text(session.sourceDescription).lineLimit(1).truncationMode(.middle)
                    .help(session.sourceDescription)
                Spacer()
                if session.checkingSources {
                    Text("统计中…").foregroundStyle(.secondary)
                } else if !session.sources.isEmpty {
                    Text(summary).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.horizontal, 13).frame(height: 39)
            .modifier(DropReceivers(session: session, destination: false))
            Divider()
            DestinationRow(session: session, board: board)
        }
        .panelBackground()
    }

    private var summary: String {
        if let size = session.sourceBytes {
            return "\(session.fileCount) 个文件 · \(Display.bytes(size))"
        }
        return "\(session.sources.count) 项"
    }
}

extension View {
    func panelBackground() -> some View {
        background(.background, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator.opacity(0.55)) }
    }
}
