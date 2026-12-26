import Charts
import SwiftUI

struct SpeedSample: Identifiable {
    let time: Double
    let speed: Double
    var id: Double { time }
}

struct ThroughputView: View {
    let samples: [SpeedSample]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("近期吞吐量")
                Spacer()
                Text("峰值 " + Display.bytes(Int64(samples.map(\.speed).max() ?? 0)) + "/秒")
                    .monospacedDigit()
            }
            .font(.callout).foregroundStyle(.secondary)
            Chart(samples) { point in
                AreaMark(x: .value("经过秒数", point.time), y: .value("每秒字节", point.speed))
                    .foregroundStyle(Gradient(colors: [.blue.opacity(0.18), .blue.opacity(0.02)]))
                LineMark(x: .value("经过秒数", point.time), y: .value("每秒字节", point.speed))
                    .foregroundStyle(.blue)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(minHeight: 38, maxHeight: 118)
            .accessibilityLabel("最近三十秒内的复制或校验速度")
        }
        .padding(12)
        .panelBackground()
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
