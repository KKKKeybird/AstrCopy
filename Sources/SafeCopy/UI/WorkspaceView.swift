import SwiftUI

struct WorkspaceView: View {
    @Bindable var board: Workspace
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Menu {
                    ForEach(board.sessions) { job in
                        Button {
                            board.current = job
                        } label: {
                            Label(
                                "\(job.title) · \(job.state.rawValue)",
                                systemImage: job === board.current ? "checkmark" : "doc.on.doc")
                        }
                    }
                } label: {
                    Label(
                        board.sessions.count > 1 ? "任务 (\(board.sessions.count))" : "任务",
                        systemImage: "sidebar.left")
                }
                .fixedSize()
                if !board.history.isEmpty {
                    Menu("历史") {
                        ForEach(board.history) { item in
                            Button(
                                "\(item.job.sources.first?.lastPathComponent ?? "文件") · \(item.date.formatted(date: .abbreviated, time: .shortened))"
                            ) {
                                board.review(item)
                            }
                        }
                        Divider()
                        Button("清除历史记录…") { confirmClear = true }
                    }
                    .fixedSize()
                    .confirmationDialog(
                        "仅移除本机的已完成任务记录，保留所有源文件和目标文件。",
                        isPresented: $confirmClear, titleVisibility: .visible
                    ) {
                        Button("清除历史记录", role: .destructive, action: board.clearHistory)
                        Button("取消", role: .cancel) {}
                    }
                }
                if let active = board.running, active !== board.current {
                    Button(active.conflictName == nil ? "查看正在传输的任务" : "处理同名冲突") {
                        board.current = active
                    }
                    .buttonStyle(.link)
                }
                Spacer()
                Button("新建任务", systemImage: "plus") { board.prepare() }
                    .keyboardShortcut("n")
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
            SessionFooter(board: board, session: board.current)
        }
        .padding(18)
        .frame(minWidth: 616, minHeight: 490)
    }
}
