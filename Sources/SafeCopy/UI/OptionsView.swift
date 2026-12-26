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
            if session.requiresDirect {
                Divider()
                Toggle(isOn: $session.allowDirect) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("允许本次使用兼容写入").fontWeight(.medium)
                        Text("目标卷不支持排他改名。仅新建文件，不覆盖已有内容。未完成的文件会提前可见，中断时请勿使用。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading)
            }
            if session.expanded {
                Divider()
                HStack {
                    Picker("复制限速", selection: $session.limitMiB) {
                        Text("不限速").tag(0)
                        ForEach([10, 25, 50, 100, 200, 500], id: \.self) { value in
                            Text("\(value) MiB/s").tag(value)
                        }
                    }
                    .fixedSize()
                    Spacer()
                    Text("仅限新增传输，校验读取不限速").font(.caption).foregroundStyle(.secondary)
                }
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
