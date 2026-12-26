import SwiftUI

struct StatusView: View {
    @Bindable var session: Session
    let storage: URL

    var body: some View {
        let info = session.progress
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.state == .running ? info.stage : session.state.rawValue).font(.headline)
                Spacer()
                if session.state == .running, session.conflictName == nil {
                    if info.speed > 0 {
                        Text(Display.bytes(Int64(info.speed)) + "/秒")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let remaining = info.remaining {
                        Text("剩余" + Display.duration(remaining)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Text(info.fraction, format: .percent.precision(.fractionLength(1))).monospacedDigit()
            }
            ProgressView(value: info.fraction).accessibilityLabel("复制和校验总进度")
            HStack {
                Text("已写入 " + Display.bytes(info.written))
                if info.reused > 0 { Text("复用 " + Display.bytes(info.reused)) }
                Text("已校验 " + Display.bytes(info.verified))
                Spacer()
                Text("共 " + Display.bytes(info.total))
            }
            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            if let name = session.conflictName {
                HStack {
                    VStack(alignment: .leading) {
                        Text("目标已存在「\(name)」").lineLimit(2).truncationMode(.middle)
                        Toggle("本次其余冲突也这样处理", isOn: $session.applyToRest).toggleStyle(.checkbox)
                    }
                    Spacer()
                    Button("跳过") { session.resolve(.skip) }
                    Button("保留两份") { session.resolve(.keep) }.buttonStyle(.borderedProminent)
                }.padding(12).panelBackground()
            } else if session.state == .running {
                Text(info.path.isEmpty ? "准备文件清单…" : info.path)
                    .lineLimit(1).truncationMode(.middle).help(info.path)
            }
            Divider()
            HStack(spacing: 14) {
                ForEach(ResultRow.Status.allCases, id: \.self) { status in
                    Button("\(status.rawValue) \(count(status))") { details(status) }
                        .buttonStyle(.link).disabled(count(status) == 0)
                }
                Spacer()
                Text("\(info.count) 个文件").foregroundStyle(.secondary)
                Button("查看明细…") { details(nil) }.controlSize(.small).disabled(info.recent.isEmpty)
            }
            if !info.recent.isEmpty {
                List(info.recent.reversed()) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(row.source).lineLimit(1).truncationMode(.middle).help(row.source)
                            Spacer()
                            Text(Display.bytes(row.size)).foregroundStyle(.secondary)
                            Text(row.status.rawValue).foregroundStyle(color(row.status))
                        }
                        if row.status != .copied { Text(row.message).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .clipShape(.rect(cornerRadius: 10)).panelBackground()
            } else { Spacer() }
            if session.state == .finished {
                Label(info.skipped > 0 ? "已结束，存在跳过项目" : "复制与校验完成，源文件已保留",
                      systemImage: info.skipped > 0 ? "info.circle" : "checkmark.circle.fill")
                    .foregroundStyle(info.skipped > 0 ? Color.orange : .green)
            }
        }
        .sheet(isPresented: $session.showDetails) {
            if let job = session.pinned { ReportView(job: job, storage: storage, filter: session.filter) }
        }
    }

    private func count(_ status: ResultRow.Status) -> Int {
        switch status {
        case .failed: session.progress.failures
        case .skipped: session.progress.skipped
        case .copied: session.progress.complete
        }
    }

    private func color(_ status: ResultRow.Status) -> Color {
        switch status {
        case .failed: .orange
        case .copied: .green
        case .skipped: .secondary
        }
    }

    private func details(_ status: ResultRow.Status?) {
        session.filter = status
        session.showDetails = true
    }
}
