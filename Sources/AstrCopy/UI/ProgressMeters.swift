import SwiftUI

struct ProgressMeters: View {
    let info: ProgressInfo

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
            GridRow {
                Text("复制")
                ProgressView(value: info.copyFraction)
                    .accessibilityLabel("复制进度")
                Text(info.copyFraction, format: .percent.precision(.fractionLength(1)))
                    .gridColumnAlignment(.trailing)
            }
            if info.verification?.readsContent != false {
                GridRow {
                    Text("校验")
                    ProgressView(value: info.verifyFraction)
                        .tint(.green).accessibilityLabel("校验进度")
                    Text(info.verifyFraction, format: .percent.precision(.fractionLength(1)))
                }
            }
        }
        .monospacedDigit()
        HStack(spacing: 10) {
            Text("已写入 " + Display.bytes(info.written))
            if info.reused > 0 { Text("复用 " + Display.bytes(info.reused)) }
            if let mode = info.verification, !mode.readsContent {
                Text(mode.title)
            } else {
                Text("已校验 " + Display.bytes(info.verified))
            }
            Spacer()
            Text("共 " + Display.bytes(info.total))
        }
        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
    }
}
