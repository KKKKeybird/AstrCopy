import SwiftUI

struct MenuBarView: View {
    let board: Workspace
    let open: () -> Void
    let quit: () -> Void

    var body: some View {
        let summary = MenuBarSummary(board: board)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("SafeCopy", systemImage: "doc.on.doc.fill").font(.headline)
                Spacer()
                Text(summary.caption).font(.callout)
                    .foregroundStyle(summary.attention > 0 ? Color.orange : .secondary)
            }
            Divider()
            if summary.sessions.isEmpty && summary.recent.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray").font(.title).foregroundStyle(.secondary)
                    Text("没有正在进行的任务")
                    Text("在 Finder 右键选择「服务 → SafeCopy…」").foregroundStyle(.secondary).font(.callout)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            } else {
                if !summary.sessions.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(summary.sessions) { session in
                                MenuTaskRow(session: session, board: board, open: open)
                            }
                        }
                    }
                    .frame(height: CGFloat(min(3, summary.sessions.count)) * 80)
                }
                if !summary.recent.isEmpty {
                    Text(
                        summary.recent.first?.result.moveState == .pending
                            || summary.recent.first?.result.moveState == .interrupted ? "待核对的移动" : "最近完成"
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(summary.recent) { record in
                        Button {
                            board.review(record)
                            open()
                        } label: {
                            HStack {
                                let warning =
                                    record.result.moveState == .pending || record.result.moveState == .interrupted
                                    || record.result.skipped > 0
                                Image(systemName: warning ? "exclamationmark.circle" : "checkmark.circle")
                                    .foregroundStyle(warning ? Color.orange : .green)
                                Text(record.job.sources.first?.lastPathComponent ?? "文件").lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(
                                    record.result.moveState?.rawValue
                                        ?? (record.result.skipped > 0
                                            ? "有跳过项" : Display.bytes(record.result.verified))
                                )
                                .font(.callout).foregroundStyle(.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Divider()
            HStack {
                Button("任务中心", systemImage: "sidebar.left", action: open)
                Button("新建任务", systemImage: "plus") { board.prepare() }
                Spacer()
                Button("退出", action: quit).help("退出 SafeCopy，停止后台传输")
            }
            .controlSize(.small)
        }
        .padding(16).frame(width: 352).fixedSize(horizontal: false, vertical: true)
    }
}
