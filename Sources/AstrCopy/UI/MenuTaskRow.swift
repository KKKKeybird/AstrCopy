import SwiftUI

struct MenuTaskRow: View {
    let session: Session
    let board: Workspace
    let open: () -> Void

    var body: some View {
        let info = session.progress
        HStack(spacing: 10) {
            Button {
                board.current = session
                open()
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(session.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(info.fraction, format: .percent.precision(.fractionLength(1))).monospacedDigit()
                    }
                    ProgressView(value: info.fraction).controlSize(.small).accessibilityLabel("复制与校验综合进度")
                    HStack(spacing: 6) {
                        Text(session.stateTitle)
                            .foregroundStyle(
                                session.state == .failed || session.conflict != nil ? Color.orange : .secondary)
                        Spacer()
                        if session.state == .running && session.conflict == nil && info.speed > 0 {
                            Text(Display.bytes(Int64(info.speed)) + "/秒")
                        }
                        if info.total > 0 { Text("共 " + Display.bytes(info.total)) }
                    }
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if [.running, .waiting, .queued].contains(session.state), session.conflict == nil {
                Button("暂停", systemImage: "pause.fill") { board.pause(session) }
                    .labelStyle(.iconOnly).help("暂停此任务")
            } else if session.state == .paused {
                Button("继续", systemImage: "play.fill") { board.start(session) }
                    .labelStyle(.iconOnly).help("继续此任务")
            } else {
                Button("查看任务", systemImage: "chevron.right") {
                    board.current = session
                    open()
                }
                .labelStyle(.iconOnly).help("打开任务详情")
            }
        }
        .frame(height: 80)
        .contextMenu {
            Button("按原设置新建") { board.repeatTask(session) }
            if [.running, .paused, .queued, .waiting, .failed].contains(session.state) {
                Button("取消任务…") { board.requestCancellation(session) }
            }
        }
    }
}
