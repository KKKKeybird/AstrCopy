import SwiftUI

struct SourceList: View {
    let session: Session
    @State private var selection: Set<URL> = []

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("文件清单").fontWeight(.medium)
                if !session.sources.isEmpty { Text("\(session.sources.count) 项").foregroundStyle(.secondary) }
                Spacer()
                Button("添加…", systemImage: "plus") { session.openPicker(destination: false) }
                    .keyboardShortcut("o")
                Button("移出", systemImage: "minus", action: removeSelected)
                    .disabled(selection.isEmpty)
                    .help("从清单移出，不会删除原文件")
            }
            .controlSize(.small)
            List(session.sources, id: \.self, selection: $selection) { url in
                HStack(spacing: 10) {
                    Image(systemName: Display.icon(for: url)).frame(width: 18).foregroundStyle(.blue)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(url.path)
                    Spacer()
                    if let size = session.sizes[url] {
                        Text(Display.bytes(size)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
                .tag(url)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onDeleteCommand(perform: removeSelected)
            .overlay {
                if session.sources.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: "square.and.arrow.down.on.square").font(.largeTitle)
                            .foregroundStyle(.blue)
                        Text("拖入要复制的文件或文件夹").font(.headline)
                        Text("也可以在 Finder 中选择项目，右键打开「服务」里的 AstrCopy…")
                            .foregroundStyle(.secondary).font(.callout)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .panelBackground()
            .modifier(DropReceivers(session: session, destination: false))
        }
    }

    private func removeSelected() {
        session.remove(selection)
        selection.removeAll()
    }
}
