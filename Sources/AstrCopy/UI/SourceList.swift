import SwiftUI

struct SourceList: View {
    let session: Session
    @State private var selection: Set<URL> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(
                    systemName: session.sources.count == 1
                        ? Display.icon(for: session.sources[0]) : "doc.on.doc.fill"
                )
                .font(.system(size: 30)).foregroundStyle(.tint).frame(width: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text("来源").font(.callout).foregroundStyle(.secondary)
                    Text(session.sources.isEmpty ? "拖入文件或文件夹" : session.title)
                        .font(.headline).lineLimit(1).truncationMode(.middle).help(session.title)
                    if !session.sources.isEmpty {
                        Text(session.sourceDescription).foregroundStyle(.secondary).lineLimit(1)
                            .truncationMode(.middle).help(session.sourceDescription).textSelection(.enabled)
                    }
                }
                Spacer()
                if session.checkingSources {
                    ProgressView().controlSize(.small)
                } else if let size = session.sourceBytes {
                    Text(Display.bytes(size)).foregroundStyle(.secondary).monospacedDigit()
                        .help("\(session.fileCount) 个文件")
                }
                if !session.sources.isEmpty {
                    Button("移出", systemImage: "minus.circle") {
                        if session.sources.count == 1 {
                            session.remove(Set(session.sources))
                        } else {
                            session.remove(selection)
                        }
                        selection.removeAll()
                    }
                    .disabled(session.sources.count > 1 && selection.isEmpty)
                    .buttonStyle(.borderless).labelStyle(.iconOnly).help("从清单移出，不删除原文件")
                }
                Button("添加…", systemImage: "plus") { session.openPicker(destination: false) }.keyboardShortcut("o")
            }
            .padding(.vertical, 7)
            if session.cloudDirectories > 0 || session.cloudFiles > 0 {
                Label(
                    session.cloudDirectories > 0
                        ? "部分云盘目录尚未下载，开始后再统计并按需读取。"
                        : "\(session.cloudFiles) 个文件仅在云端，开始后按需下载。", systemImage: "icloud.and.arrow.down"
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            if session.sources.count > 1 {
                List(session.sources, id: \.self, selection: $selection) { url in
                    HStack {
                        Label(url.lastPathComponent, systemImage: Display.icon(for: url)).lineLimit(1)
                            .truncationMode(.middle).help(url.path)
                        Spacer()
                        if let size = session.sizes[url] {
                            Text(Display.bytes(size)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .tag(url)
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
                .frame(height: CGFloat(min(6, session.sources.count)) * 29 + 10)
                .onDeleteCommand {
                    session.remove(selection)
                    selection.removeAll()
                }
            }
        }
        .modifier(DropReceivers(session: session, destination: false))
    }
}
