import SwiftUI

struct OptionsView: View {
    @Bindable var session: Session
    var body: some View {
        Section {
            Picker("操作", selection: $session.move) {
                Text("复制").tag(false)
                Text("移动").tag(true)
            }
            .pickerStyle(.segmented)
            Picker("遇到同名文件", selection: $session.collision) {
                ForEach(Transfer.Collision.files.filter { !session.requiresDirect || !$0.replaces }, id: \.self) {
                    option in
                    Text(option.rawValue).tag(option)
                }
            }
            VerificationPicker(title: "校验", selection: $session.verification)
            if !session.verification.readsContent {
                Label(session.verification.detail, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            if session.move {
                Label("复制完成后需另行确认移除来源。失败或跳过会保留全部来源。", systemImage: "shield")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            if session.collision.replaces {
                HStack {
                    Toggle("覆盖时保留旧版", isOn: $session.keepPrevious)
                    Spacer()
                    Text("同名目录合并，保留其他文件").foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            if session.requiresDirect {

                Toggle(isOn: $session.allowDirect) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("允许本次使用兼容写入").fontWeight(.medium)
                        Text("目标卷不支持排他改名。仅新建文件，不覆盖已有内容。未完成的文件会提前可见，中断时请勿使用。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        Section {
            Button {
                session.expanded.toggle()
            } label: {
                HStack {
                    Image(systemName: session.expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).foregroundStyle(.secondary).frame(width: 12)
                    Text("更多选项")
                    Spacer()
                    if !session.expanded && session.limitMiB != 0 {
                        Text("\(session.limitMiB) MiB/s").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 24).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityValue(session.expanded ? "已展开" : "已折叠")
        }
        if session.expanded {
            Section {
                Toggle("修改日期", isOn: $session.keepDate)
                Toggle("POSIX 权限", isOn: $session.keepPermissions)
                Toggle("扩展属性与 Finder 标签", isOn: $session.keepXattrs)
            } header: {
                Text("复制文件属性")
            } footer: {
                Text("权限仅含读、写、执行，不改变属主和 ACL。始终保留资源分支和隔离标记。")
            }
            Section("传输行为") {
                Picker("复制限速", selection: $session.limitMiB) {
                    ForEach(Preferences.limits, id: \.self) { n in
                        Text(n == 0 ? "不限速" : "\(n) MiB/s").tag(n)
                    }
                }
                .help("仅限制新增传输，不限制校验读取")
                Toggle("防止空闲睡眠", isOn: $session.stayAwake)
                if !session.move { Toggle("全部成功后关窗", isOn: $session.closeOnSuccess) }
                if !session.collision.replaces { Toggle("合并同名目录", isOn: $session.mergeFolders) }
                if session.collision == .ask && !session.requiresDirect {
                    Toggle("覆盖时保留旧版", isOn: $session.keepPrevious)
                }
            }
        }
    }
}
