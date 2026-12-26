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
            HStack(spacing: 10) {
                Text("目标").foregroundStyle(.secondary)
                Image(systemName: "folder.badge.plus").foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    if let destination = session.destination {
                        Text(destination.path).lineLimit(1).truncationMode(.middle)
                            .help(destination.path).textSelection(.enabled)
                        if let free = session.space, session.state == .draft {
                            let low = free < (session.sourceBytes ?? 0)
                            Text((low ? "空间可能不足 · 可用 " : "可用 ") + Display.bytes(free))
                                .font(.caption)
                                .foregroundStyle(low ? Color.orange : .secondary)
                        }
                    } else {
                        Text("从 Finder 拖入一个文件夹").foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if session.checkingDestination { ProgressView().controlSize(.small) }
                if session.state == .draft {
                    if !board.recent.isEmpty {
                        Menu("最近") {
                            ForEach(board.recent, id: \.self) { path in
                                Button(path) {
                                    session.chooseTarget([URL(filePath: path, directoryHint: .isDirectory)])
                                }
                            }
                            Divider()
                            Button("清空最近位置", action: board.clearRecent)
                        }
                        .fixedSize()
                    }
                    Button("浏览…") { session.openPicker(destination: true) }
                }
            }
            .padding(.horizontal, 13).frame(minHeight: 52)
            .modifier(DropReceivers(session: session, destination: true))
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
