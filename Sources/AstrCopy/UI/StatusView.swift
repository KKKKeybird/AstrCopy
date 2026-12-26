import SwiftUI

struct StatusView: View {
    @Bindable var session: Session
    let storage: URL

    var body: some View {
        let info = session.progress
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.stateTitle).font(.headline)
                Spacer()
                if session.state == .running, session.conflictName == nil {
                    if info.speed > 0 {
                        Text(Display.bytes(Int64(info.speed)) + "/秒")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let remaining = info.remaining {
                        Text("当前阶段剩余" + Display.duration(remaining)).monospacedDigit().foregroundStyle(.secondary)
                    }
                } else if session.state == .finished || session.state == .paused || session.state == .failed,
                    info.elapsed > 0
                {
                    Text("本轮用时 " + Display.elapsed(info.elapsed)).monospacedDigit().foregroundStyle(.secondary)
                    if info.elapsed >= 1, info.written > 0 {
                        Text("平均写入 " + Display.bytes(Int64(Double(info.written) / info.elapsed)) + "/秒")
                            .monospacedDigit().foregroundStyle(.secondary)
                            .help("本轮新增写入量除以本轮总用时，包含扫描、等待与校验")
                    }
                }
            }
            ProgressMeters(info: info)
            if let conflict = session.conflict {
                ConflictView(session: session, conflict: conflict)
            } else if session.state == .running {
                HStack {
                    Text(info.path.isEmpty ? "准备文件清单…" : info.path)
                        .lineLimit(1).truncationMode(.middle).help(info.path)
                    Spacer()
                    if let size = info.currentSize, size >= CopyWorker.blockSize,
                        let offset = info.currentBytes
                    {
                        Text(Display.bytes(offset) + " / " + Display.bytes(size))
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            if session.requiresDirect && session.state != .finished {
                Label("兼容写入期间，目标目录中可能有未完成的文件。", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary).font(.callout)
            }
            Divider()
            HStack(spacing: 14) {
                ForEach(session.verification.statuses, id: \.self) { status in
                    Button("\(status.rawValue) \(count(status))") { details(status) }
                        .buttonStyle(.link).disabled(count(status) == 0)
                }
                Spacer()
                Text("\(info.count) 个文件").foregroundStyle(.secondary)
                Button("文件日志…", systemImage: "list.bullet.rectangle") { details(nil) }.controlSize(.small)
                    .disabled(info.recent.isEmpty)
            }
            if session.samples.count >= 2, session.conflictName == nil, session.state == .running,
                info.recent.isEmpty || (info.currentSize ?? 0) >= CopyWorker.blockSize
            {
                ThroughputView(samples: session.samples)
            } else if !info.recent.isEmpty {
                List(info.recent.reversed()) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(row.source).lineLimit(1).truncationMode(.middle).help(row.source)
                            Spacer()
                            Text(Display.bytes(row.size)).foregroundStyle(.secondary)
                            Text(
                                row.finalAction.rawValue == row.status.rawValue
                                    ? row.status.rawValue : row.finalAction.rawValue + " · " + row.status.rawValue
                            )
                            .foregroundStyle(color(row.status))
                        }
                        if row.status != .copied { Text(row.message).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    .contextMenu { ResultActions(row: row) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .clipShape(.rect(cornerRadius: 10)).panelBackground()
            } else {
                Spacer()
            }
            if session.state == .finished {
                if session.targetCloud != nil && info.complete > 0 {
                    Label("仅确认本机写入，云端同步进度请在 Finder 中查看。", systemImage: "icloud")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if info.endedEarly == true {
                    Label("任务提前结束，未完成的文件请查看文件日志。", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                } else if let status = info.moveState {
                    switch status {
                    case .pending:
                        Label("复制完成（\(session.verification.title)）。请确认移动或保留来源。", systemImage: "shield")
                            .foregroundStyle(.secondary)
                    case .interrupted:
                        Label("清理中断，部分来源可能已移除。请逐项核对两端。", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    case .retained:
                        Label("已保留全部来源" + (info.skipped > 0 ? "，存在跳过项。" : "。"), systemImage: "info.circle")
                    case .moved:
                        Label("移动完成，已移除已核对的来源。", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                } else {
                    Label(
                        info.skipped > 0 ? "已结束，存在跳过项目" : "复制完成（\(session.verification.title)），源文件已保留",
                        systemImage: info.skipped > 0 ? "info.circle" : "checkmark.circle.fill"
                    )
                    .foregroundStyle(info.skipped > 0 ? Color.orange : .green)
                }
            }
        }
        .sheet(isPresented: $session.showDetails) {
            if let job = session.pinned {
                ReportView(job: job, storage: storage, counts: info.actionCounts, filter: session.filter)
            }
        }
    }

    private func count(_ status: ResultRow.Status) -> Int {
        switch status {
        case .failed: session.progress.failures
        case .skipped: session.progress.skipped
        case .copied, .unchecked, .sizeOnly: session.progress.complete
        }
    }

    private func color(_ status: ResultRow.Status) -> Color {
        switch status {
        case .failed: .orange
        case .copied: .green
        case .skipped, .unchecked, .sizeOnly: .secondary
        }
    }

    private func details(_ status: ResultRow.Status?) {
        session.filter = status
        session.showDetails = true
    }
}
