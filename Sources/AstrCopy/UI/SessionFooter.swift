import SwiftUI

struct SessionFooter: View {
    let board: Workspace
    @Bindable var session: Session

    var body: some View {
        HStack(spacing: 10) {
            if session.state == .draft {
                if session.sources.isEmpty {
                    Button("启用 Finder 右键菜单…", systemImage: "cursorarrow.click") { board.openSettings?(.finder) }
                        .buttonStyle(.link).font(.callout)
                } else if session.destination == nil {
                    Label("请选择目标文件夹", systemImage: "folder").font(.callout).foregroundStyle(.secondary)
                } else if let size = session.sourceBytes {
                    Text("\(session.fileCount) 个文件 · " + Display.bytes(size)).font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else if let destination = session.destination {
                Button("在 Finder 中显示", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                }
                .labelStyle(.iconOnly).help("在 Finder 中显示目标文件夹")
            }
            Spacer()
            if [.queued, .running, .waiting, .failed, .paused].contains(session.state) {
                Button("取消任务…") { session.showDiscard = true }
                    .confirmationDialog(
                        "取消后无法继续。已有清单的任务会保留文件日志，已完成的文件和来源不会删除。",
                        isPresented: $session.showDiscard, titleVisibility: .visible
                    ) {
                        if session.pinned?.direct != true {
                            Button("取消并清理本任务残片", role: .destructive) {
                                board.cancelTransfer(session, removingPartials: true)
                            }
                        }
                        Button("取消并保留残片") { board.cancelTransfer(session, removingPartials: false) }
                        Button("返回", role: .cancel) {}
                    } message: {
                        Text(
                            session.pinned?.direct == true
                                ? "兼容模式会保留目标目录里尚未完成的文件。请按此任务的文件名核对。"
                                : "保留残片会在目标目录留下隐藏的 .part 文件。")
                    }
            }
            switch session.state {
            case .draft:
                Button("取消") { board.dismiss(session, closeIfEmpty: true) }
                Button(
                    board.active.count >= board.parallelism || board.cleaning != nil
                        ? "加入队列" : (session.move ? "开始移动" : "开始复制")
                ) { board.start(session) }
                .buttonStyle(.borderedProminent).disabled(!session.canStart)
                .keyboardShortcut(.return, modifiers: [.command])
            case .preparing:
                ProgressView().controlSize(.small)
                Button("取消检查") { board.pause(session) }
            case .cleaning:
                ProgressView().controlSize(.small)
                Button("停止清理") { board.stopCleanup() }
            case .discarding:
                ProgressView().controlSize(.small)
                Text("正在结束任务并保存日志…").foregroundStyle(.secondary)
            case .queued:
                if let n = board.position(session), n > 1 { Button("优先执行") { board.prioritize(session) } }
                Button("暂停排队") { board.pause(session) }
            case .running:
                Button("暂停", systemImage: "pause.fill") { board.pause(session) }
            case .pausing:
                ProgressView().controlSize(.small)
                Text(session.cancelAfterStop == nil ? "正在保存进度…" : "正在停止传输…").foregroundStyle(.secondary)
            case .waiting:
                Button("暂停重试") { board.pause(session) }
                Button("立即重试") { board.start(session) }.buttonStyle(.borderedProminent)
            case .failed, .paused:
                if let job = session.pinned, job.locations != nil {
                    Menu("重新定位") {
                        ForEach(job.sourceParents, id: \.self) { parent in
                            Button("来源所在文件夹 · " + parent.path + "…") {
                                session.reselect(sourceParent: parent, in: board.storage)
                            }
                        }
                        Divider()
                        Button("确认原目标文件夹…") { session.reselect(in: board.storage) }
                    }
                    .fixedSize()
                    .help("当设备重挂后路径变化时，选择原位置并核对身份")
                }
                Button(session.state == .failed ? "重试未完成项" : "继续") {
                    session.failuresInARow = 0
                    board.start(session)
                }
                .buttonStyle(.borderedProminent)
            case .finished:
                if session.progress.moveState == .pending {
                    Button("确认移动…") { session.showMoveConfirmation = true }
                        .buttonStyle(.borderedProminent).disabled(board.busy)
                        .help(board.busy ? "其他传输结束或暂停后才能清理来源" : "检查来源清单后再确认")
                        .sheet(isPresented: $session.showMoveConfirmation) {
                            MoveConfirmation(board: board, session: session)
                        }
                }
                if let job = session.pinned, job.verificationMode.readsContent, session.progress.complete > 0 {
                    Button("复查目标…") { session.showReview = true }
                        .help("重新读取目标文件，与本任务保存的 SHA-256 比较")
                        .sheet(isPresented: $session.showReview) {
                            TargetReviewView(job: job, storage: board.storage)
                        }
                }
                Button(session.progress.moveState == .pending ? "稍后处理" : "完成") {
                    board.dismiss(session, closeIfEmpty: true)
                }
            }
        }
        .controlSize(.large)
    }
}
