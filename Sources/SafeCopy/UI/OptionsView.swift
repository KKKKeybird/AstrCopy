import SwiftUI

struct OptionsView: View {
    @Bindable var session: Session
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 20) {
                Picker("遇到同名", selection: $session.collision) {
                    ForEach(Transfer.Collision.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                Divider().frame(height: 20)
                Picker("校验", selection: $session.strict) {
                    Text("标准 · 回读目标").tag(false)
                    Text("严格 · 重读两端").tag(true)
                }
                .help("标准校验比较传输时的分块 SHA-256 与目标回读结果。严格校验还会再次读取来源。")
            }
            if session.expanded {
                Divider()
                HStack {
                    Toggle("保留修改时间", isOn: $session.keepDate)
                    Spacer()
                    Toggle("防止空闲睡眠", isOn: $session.stayAwake)
                    Spacer()
                    Toggle("成功后关窗", isOn: $session.closeOnSuccess)
                }
                .toggleStyle(.checkbox)
            }
        }
        .padding(13)
        .panelBackground()
    }
}
