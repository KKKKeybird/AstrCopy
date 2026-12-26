import SwiftUI

struct DestinationRow: View {
    let session: Session
    let board: Workspace

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: session.destination == nil ? "folder.badge.plus" : "folder.fill")
                .font(.system(size: 30)).symbolRenderingMode(.hierarchical).foregroundStyle(.blue).frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                if let provider = session.targetCloud {
                    Label(provider == .iCloud ? "目标 · iCloud 云盘" : "目标 · 云盘", systemImage: "icloud")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("目标").font(.callout).foregroundStyle(.secondary)
                }
                if let destination = session.destination {
                    Text(destination.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(destination.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        .textSelection(.enabled).help(destination.path)
                } else {
                    Text("拖入目标文件夹").font(.headline)
                    Text("从 Finder 拖到这里，或点右侧选择").foregroundStyle(.secondary).font(.callout)
                }
            }
            if session.destination != nil, let free = session.space, session.state == .draft {
                let low = free < (session.sourceBytes ?? 0)
                Text((low ? "空间可能不足 · " : (session.targetCloud == nil ? "可用 " : "本机可用 ")) + Display.bytes(free))
                    .font(.callout).foregroundStyle(low ? Color.orange : .secondary)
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
                Button(session.destination == nil ? "选择…" : "更改…") { session.openPicker(destination: true) }
            }
        }
        .padding(.horizontal, session.state == .draft ? 0 : 13).padding(.vertical, 7)
        .modifier(DropReceivers(session: session, destination: true))
    }
}
