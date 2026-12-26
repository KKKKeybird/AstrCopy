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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("任务中心").font(.headline)
                Spacer()
                Menu {
                    Button("全部暂停", action: board.pauseAll)
                        .disabled(!open.contains { [.running, .queued, .waiting].contains($0.state) })
                    Button("全部继续", action: board.resumeAll).disabled(!open.contains { $0.state == .paused })
                } label: {
                    Label("批量操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            .padding(.horizontal, 14).padding(.top, 18)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    Text("当前任务  \(open.count)").font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary).padding(.horizontal, 8)
                    ForEach(open) { job in
                        Button {
                            board.current = job
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: job.move ? "arrow.right.circle.fill" : "doc.on.doc")
                                        .foregroundStyle(.tint)
                                    Text(job.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                }
                                if let dest = job.destination {
                                    Text("→ " + dest.lastPathComponent).lineLimit(1).help(dest.path)
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                if [.running, .paused, .pausing, .waiting, .failed].contains(job.state) {
                                    ProgressView(value: job.progress.fraction).controlSize(.small)
                                        .accessibilityLabel("任务进度")
                                }
                                HStack {
                                    Text(job.stateTitle)
                                        .foregroundStyle(
                                            job.conflict != nil || job.state == .failed ? Color.orange : .secondary)
                                    Spacer()
                                    if job.state == .running && job.progress.speed > 0 {
                                        Text(Display.bytes(Int64(job.progress.speed)) + "/秒")
                                    } else if let n = board.position(job) {
                                        Text("第 \(n) 位")
                                    } else if job.state == .paused {
                                        Text(job.progress.fraction, format: .percent)
                                    }
                                }
                                .monospacedDigit().font(.caption)
                            }
                            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Color.accentColor.opacity(job === board.current ? 0.14 : 0),
                                in: .rect(cornerRadius: 9)
                            )
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if job.state == .queued { Button("优先执行") { board.prioritize(job) } }
                            if [.running, .queued, .waiting].contains(job.state) {
                                Button("暂停") { board.pause(job) }
                            }
                            if [.paused, .failed].contains(job.state) { Button("继续") { board.start(job) } }
                            if job.state == .draft { Button("关闭草稿") { board.dismiss(job) } }
                        }
                    }
                    Divider().padding(.vertical, 7)
                    HStack {
                        Text("历史记录").font(.subheadline.weight(.medium))
                        Spacer()
                        if !board.history.isEmpty {
                            Button("清空…") { confirmClear = true }.buttonStyle(.link).disabled(board.busy)
                        }
                    }
                    .foregroundStyle(.secondary).padding(.horizontal, 8)
                    if board.history.isEmpty {
                        Text("已完成的任务会显示在这里").font(.callout).foregroundStyle(.secondary).padding(8)
                    } else {
                        TextField("搜索来源或目标", text: $search).textFieldStyle(.roundedBorder).padding(.horizontal, 6)
                        if results.isEmpty { Text("没有匹配的任务").foregroundStyle(.secondary).padding(8) }
                        ForEach(results) { record in
                            Button {
                                board.review(record)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Image(
                                            systemName: record.job.move == true
                                                ? "arrow.right.circle.fill" : "doc.on.doc")
                                        Text(record.job.sources.first?.lastPathComponent ?? "文件").lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Text("→ " + record.job.destination.lastPathComponent).lineLimit(1)
                                        .help(record.job.destination.path)
                                    HStack {
                                        Text(
                                            record.result.moveState?.rawValue
                                                ?? (record.result.skipped > 0 ? "有跳过项" : "已完成")
                                        )
                                        .foregroundStyle(
                                            record.result.moveState == .pending
                                                || record.result.moveState == .interrupted
                                                || record.result.skipped > 0 ? Color.orange : .secondary)
                                        Spacer()
                                        Text(record.date, format: .dateTime.month().day().hour().minute())
                                    }
                                    .font(.caption)
                                }
                                .foregroundStyle(.secondary).padding(9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    Color.accentColor.opacity(board.current.id == record.id ? 0.14 : 0),
                                    in: .rect(cornerRadius: 9)
                                )
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("查看结果") { board.review(record) }
                                Button("重新扫描并新建复制任务") { board.duplicate(record.job) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            Divider()
            HStack {
                Picker("同时运行", selection: Binding(get: { board.parallelism }, set: board.setParallelism)) {
                    ForEach(1...4, id: \.self) { count in Text("\(count) 个任务").tag(count) }
                }
                .fixedSize()
                Spacer()
            }
            .controlSize(.small).padding(.horizontal, 14).padding(.bottom, 14)
            .help("共享写入目录或存在读写冲突时自动排队。调低上限不会打断运行中的任务。")
        }
        .frame(width: 232).background(.bar)
        .confirmationDialog(
            "清空本机历史记录和复查清单？待确认移动将保留来源，之后无法继续清理。", isPresented: $confirmClear, titleVisibility: .visible
        ) {
            Button("清空记录", role: .destructive, action: board.clearHistory)
            Button("取消", role: .cancel) {}
        }
    }
}
