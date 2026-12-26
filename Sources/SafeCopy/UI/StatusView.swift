import SwiftUI

struct StatusView: View {
    @Bindable var session: Session
    var body: some View {
        let info = session.progress
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.state == .running ? info.stage : session.state.rawValue).font(.headline)
                Spacer()
                if session.state == .running, info.speed > 0, session.conflictName == nil {
                    Text(Display.bytes(Int64(info.speed)) + "/秒")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Text(info.fraction, format: .percent.precision(.fractionLength(1))).monospacedDigit()
            }
            ProgressView(value: info.fraction).accessibilityLabel("复制和校验总进度")
            HStack {
                Text("已写入 " + Display.bytes(info.written))
                Text("复用 " + Display.bytes(info.reused))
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
            HStack(spacing: 18) {
                Label("已校验 \(info.complete)", systemImage: "checkmark.circle").foregroundStyle(.green)
                Label("跳过 \(info.skipped)", systemImage: "forward.end")
                Label("失败 \(info.failures)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(info.failures > 0 ? Color.orange : .secondary)
                Spacer()
                Text("\(info.count) 个文件").foregroundStyle(.secondary)
            }
            if info.messages.isEmpty {
                Spacer()
                if session.state == .finished {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.largeTitle)
                        Text("复制与校验完成").font(.headline)
                        Text("所有源文件均已保留").foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(info.messages.enumerated()), id: \.offset) { _, message in
                            Text(message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            Divider()
                        }
                    }.padding(10)
                }.panelBackground()
            }
        }
    }
}
