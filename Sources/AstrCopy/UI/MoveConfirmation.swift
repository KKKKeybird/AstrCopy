import SwiftUI

struct MoveConfirmation: View {
    let board: Workspace
    @Bindable var session: Session
    @State private var acknowledged = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("确认完成移动", systemImage: "exclamationmark.triangle").font(.title2.weight(.semibold))
            Text("已复制 \(session.progress.complete) 个文件，共 " + Display.bytes(session.progress.total))
            Label(
                session.verification.title + " · " + session.verification.detail,
                systemImage: session.verification.readsContent ? "checkmark.shield" : "exclamationmark.triangle"
            )
            .foregroundStyle(session.verification.readsContent ? Color.primary : Color.orange)
            if !session.keepXattrs { Text("未选择的扩展属性和 Finder 标签会随来源移除。").foregroundStyle(.orange) }
            if let location = session.destination {
                Text("目标   " + location.path).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
            if session.targetCloud != nil {
                Label("本机写入完成不代表云端已同步。请先在 Finder 中确认上传完成。", systemImage: "icloud.and.arrow.up")
                    .foregroundStyle(.orange)
            }
            if session.cloudSource {
                Label("移除云盘来源也可能同步删除其他设备上的文件。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text("将移除以下来源及其中已核对的内容").font(.headline)
            List(session.sources, id: \.self) { url in
                Text(url.path).lineLimit(2).truncationMode(.middle).help(url.path).textSelection(.enabled)
            }
            .frame(height: 145)
            Text("确认后会核对文件身份、大小与修改时间，再逐项永久移除来源。副本不保留属主、ACL 和创建时间。中途停止可能只清理一部分。请停止其他程序的写入。")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Toggle(
                session.verification.readsContent ? "我已核对来源和目标，了解移除不经过废纸篓" : "我了解未校验内容，仍要永久删除来源，不经过废纸篓",
                isOn: $acknowledged)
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
