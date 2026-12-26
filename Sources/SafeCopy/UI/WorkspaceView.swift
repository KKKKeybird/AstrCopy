import SwiftUI

struct WorkspaceView: View {
    @Bindable var board: Workspace

    var body: some View {
        HStack(spacing: 0) {
            if board.sidebarVisible {
                TaskSidebar(board: board)
                Divider()
            }
            VStack(spacing: 14) {
                HStack {
                    Button("任务中心", systemImage: "sidebar.left") { board.sidebarVisible.toggle() }
                        .labelStyle(.iconOnly).help("显示或隐藏任务中心")
                        .keyboardShortcut("s", modifiers: [.command, .control])
                    Text(board.current.move ? "移动" : "复制").font(.headline)
                    if !board.active.isEmpty {
                        Text("运行中 \(board.active.count) / \(board.parallelism)").foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    if let waiting = board.active.first(where: { $0.conflict != nil && $0 !== board.current }) {
                        Button("处理同名冲突") { board.current = waiting }.buttonStyle(.link)
                    }
                    Spacer()
                    if board.current.state == .finished, let job = board.current.pinned {
                        Button("重新扫描", systemImage: "arrow.clockwise") { board.duplicate(job) }
                            .help("复制来源和目标到新草稿，重新检查文件")
                    }
                    Button("新建任务", systemImage: "plus") { board.prepare() }.keyboardShortcut("n")
                }
                .controlSize(.small)
                LocationView(session: board.current, board: board).id(board.current.id)
                if board.current.state == .draft {
                    SourceList(session: board.current).id(board.current.id)
                    OptionsView(session: board.current)
                } else {
                    StatusView(session: board.current, storage: board.storage).id(board.current.id)
                }
                if let notice = board.current.notice {
                    Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                SessionFooter(board: board, session: board.current).id(board.current.id)
            }
            .padding(18)
            .frame(minWidth: 616, minHeight: 530)
        }
    }
}
