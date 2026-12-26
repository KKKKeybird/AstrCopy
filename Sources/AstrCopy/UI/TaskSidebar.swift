import SwiftUI

struct TaskSidebar: View {
    let board: Workspace
    @State private var confirmClear = false
    @State private var search = ""

    private var open: [Session] { board.sessions.filter { $0.state != .finished } }
    private var results: [FinishedTransfer] {
        board.history.filter { item in
            search.isEmpty || item.job.destination.path.localizedCaseInsensitiveContains(search)
                || item.job.sources.contains { $0.lastPathComponent.localizedCaseInsensitiveContains(search) }
        }
    }
    private var selection: Binding<UUID?> {
        Binding(
            get: { board.current.id },
            set: { id in
                if let job = open.first(where: { $0.id == id }) {
                    board.current = job
                } else if let record = results.first(where: { $0.id == id }) {
                    board.review(record)
                }
            })
    }
    var body: some View {
        List(selection: selection) {
            Section {
                ForEach(open) { job in
                    VStack(alignment: .leading, spacing: 5) {
                        Label(job.title, systemImage: job.move ? "arrow.right.circle" : "doc.on.doc")
                            .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        if job.state != .draft || job.destination != nil {
                            HStack {
                                Text(job.stateTitle)
                                Spacer()
                                if job.state == .running && job.progress.speed > 0 {
                                    Text(Display.bytes(Int64(job.progress.speed)) + "/秒")
                                } else if let n = board.position(job) {
                                    Text("第 \(n) 位")
                                } else if let dest = job.destination {
                                    Text(dest.lastPathComponent).lineLimit(1).help(dest.path)
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        if [.running, .paused, .waiting, .failed, .pausing].contains(job.state) {
                            ProgressView(value: job.progress.fraction).controlSize(.small)
                                .accessibilityLabel("任务进度")
                        }
                    }
                    .padding(.vertical, 5).tag(job.id)
                    .contextMenu {
                        Button("按原设置新建") { board.repeatTask(job) }
                        if job.state == .queued { Button("优先执行") { board.prioritize(job) } }
                        if [.running, .queued, .waiting].contains(job.state) { Button("暂停") { board.pause(job) } }
                        if [.paused, .failed].contains(job.state) { Button("继续") { board.start(job) } }
                        if [.running, .paused, .queued, .waiting, .failed].contains(job.state) {
                            Button("取消任务…") { board.requestCancellation(job) }
                        }
                        if job.state == .draft { Button("关闭草稿") { board.dismiss(job) } }
                    }
                }
            } header: {
                HStack {
                    Text("当前任务 \(open.count)")
                    Spacer()
                    Menu("批量操作", systemImage: "ellipsis.circle") {
                        Button("全部暂停", action: board.pauseAll)
                            .disabled(!open.contains { [.running, .queued, .waiting].contains($0.state) })
                        Button("全部继续", action: board.resumeAll).disabled(!open.contains { $0.state == .paused })
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize()
                }
            }
            Section {
                if board.history.isEmpty {
                    Text("暂无已完成任务").font(.callout).foregroundStyle(.secondary)
                } else {
                    TextField("搜索来源或目标", text: $search).textFieldStyle(.roundedBorder)
                    if results.isEmpty { Text("没有匹配的任务").foregroundStyle(.secondary) }
                    ForEach(results) { record in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(
                                record.job.sources.first?.lastPathComponent ?? "文件",
                                systemImage: record.result.moveState == .pending
                                    || record.result.moveState == .interrupted || record.result.endedEarly == true
                                    || record.result.skipped > 0 ? "exclamationmark.circle" : "checkmark.circle"
                            )
                            .lineLimit(1).truncationMode(.middle)
                            Text("→ " + record.job.destination.lastPathComponent).help(record.job.destination.path)
                                .lineLimit(1)
                            HStack {
                                Text(record.result.historyTitle)
                                Spacer()
                                Text(record.date, format: .dateTime.month().day().hour().minute())
                            }
                        }
                        .font(.callout).padding(.vertical, 4).tag(record.id)
                        .contextMenu {
                            Button("查看结果") { board.review(record) }
                            Button("文件日志…") {
                                board.review(record)
                                board.current.filter = nil
                                board.current.showDetails = true
                            }
                            Button("按原设置新建") { board.repeatTask(Session(finished: record)) }
                            Button("重新扫描并新建复制任务") { board.duplicate(record.job) }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("历史记录")
                    Spacer()
                    if !board.history.isEmpty {
                        Button("清空…") { confirmClear = true }.buttonStyle(.borderless).disabled(board.busy)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Finder 设置", systemImage: "folder.badge.gearshape") { board.openSettings?(.finder) }
                Spacer()
                Button("设置", systemImage: "gearshape") { board.openSettings?(.general) }.labelStyle(.iconOnly)
                    .help("设置 (⌘,)")
            }
            .buttonStyle(.borderless).padding(16)
        }
        .confirmationDialog(
            "清空本机历史记录和复查清单？待确认移动将保留来源，之后无法继续清理。", isPresented: $confirmClear, titleVisibility: .visible
        ) {
            Button("清空记录", role: .destructive, action: board.clearHistory)
            Button("取消", role: .cancel) {}
        }
    }
}
