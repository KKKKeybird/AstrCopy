import SwiftUI

struct TargetReviewView: View {
    let job: Transfer
    let storage: URL
    @State private var progress = TargetReview.Progress()
    @State private var failure: String?
    @State private var finished = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("复查目标").font(.title3.weight(.semibold))
                Spacer()
                Text("SHA-256").font(.callout.monospaced()).foregroundStyle(.secondary)
            }
            Text(job.destination.path).lineLimit(1).truncationMode(.middle)
                .help(job.destination.path).textSelection(.enabled)
            Text("只读取本次已校验的目标文件，与复制时保存的摘要比较。无需连接来源。")
                .foregroundStyle(.secondary)
            ProgressView(value: progress.fraction).accessibilityLabel("复查进度")
            HStack {
                Text("已检查 \(progress.count) / \(progress.total)")
                Text("一致 \(progress.passed)")
                Text("异常 \(progress.failed)")
                    .foregroundStyle(progress.failed > 0 ? Color.orange : .primary)
                Spacer()
                Text("已读 " + Display.bytes(progress.read)).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .textSelection(.enabled)
            } else if finished {
                if progress.failed == 0 {
                    Label("所有已检查文件的内容与记录一致", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Label(
                        progress.failed > progress.problems.count ? "仅显示前 100 项异常" : "有文件发生变化或无法读取",
                        systemImage: "exclamationmark.circle"
                    )
                    .foregroundStyle(.orange)
                }
            } else {
                Text(progress.current.isEmpty ? "正在核对设备与记录…" : progress.current)
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if !progress.problems.isEmpty {
                List(progress.problems) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.path).lineLimit(2).truncationMode(.middle).help(item.path)
                        Text(item.reason).foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                }
                .listStyle(.inset).frame(height: 160)
            }
            HStack {
                Spacer()
                if finished {
                    Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("停止复查") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(width: 530, alignment: .leading)
        .padding(20)
        .task {
            do {
                progress = try await TargetReview.run(job, storage: storage) { update in
                    progress = update
                }
            } catch is CancellationError {
                return
            } catch {
                failure = "未完成复查 · " + error.localizedDescription
            }
            finished = true
        }
    }
}
