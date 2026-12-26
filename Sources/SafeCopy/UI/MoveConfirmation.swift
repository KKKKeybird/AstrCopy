import SwiftUI

struct MoveConfirmation: View {
    let board: Workspace
    @Bindable var session: Session
    @State private var acknowledged = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("确认完成移动", systemImage: "exclamationmark.triangle").font(.title2.weight(.semibold))
            Text("目标已校验 \(session.progress.complete) 个文件，共 " + Display.bytes(session.progress.total))
            if let location = session.destination {
                Text("目标   " + location.path).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
            Text("将移除以下来源及其中已核对的内容").font(.headline)
            List(session.sources, id: \.self) { url in
                Text(url.path).lineLimit(2).truncationMode(.middle).help(url.path).textSelection(.enabled)
            }
            .frame(height: 145)
            Text("确认后会重新读取两端，整批通过后逐项永久移除源文件和空目录。副本不保留完整权限、ACL 和创建时间。中途停止可能只清理一部分。请保持两端连接，并停止其他程序的写入。")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Toggle("我已核对来源和目标，了解移除不经过废纸篓", isOn: $acknowledged)
            HStack {
                Button("保留来源，改为复制") { finish(false) }
                Spacer()
                Button("取消") { session.showMoveConfirmation = false }.keyboardShortcut(.cancelAction)
                Button("永久移除来源", role: .destructive) { finish(true) }.disabled(!acknowledged || board.busy)
            }
        }
        .padding(20).frame(width: 570)
    }
    private func finish(_ remove: Bool) {
        session.showMoveConfirmation = false
        board.finishMove(session, remove: remove)
    }
}
