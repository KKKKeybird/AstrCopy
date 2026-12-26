import SwiftUI

struct SessionFooter: View {
    let board: Workspace
    @Bindable var session: Session

    var body: some View {
        HStack(spacing: 10) {
            if session.state == .draft {
                Button(session.expanded ? "收起选项" : "更多选项",
                       systemImage: session.expanded ? "chevron.down" : "chevron.right") {
                    session.expanded.toggle()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            } else if let destination = session.destination {
                Button("在 Finder 中显示", systemImage: "folder") {
                    NSWorkspace.shared.open(destination)
                }
            }
            Spacer()
            switch session.state {
            case .draft:
                Button("取消") { board.dismiss(session) }
                Button(board.running == nil ? "开始复制" : "加入队列") { board.start(session) }
                    .buttonStyle(.borderedProminent).disabled(!session.canStart)
                    .keyboardShortcut(.return, modifiers: [.command])
            case .queued:
                Button("退出排队") { board.pause(session) }
            case .running:
                Button("暂停", systemImage: "pause.fill") { board.pause(session) }
            case .pausing:
                ProgressView().controlSize(.small)
                Text("正在保存进度…").foregroundStyle(.secondary)
            case .failed, .paused, .waiting:
                Button("新建任务") { board.prepare() }
                Button(session.state == .failed ? "重试未完成项" : "继续") { board.start(session) }
                    .buttonStyle(.borderedProminent)
            case .finished:
                Button("完成") { board.dismiss(session) }.buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
    }
}
