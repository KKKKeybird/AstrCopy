import SwiftUI

struct PreferencesView: View {
    @Bindable var board: Workspace
    let page: SettingsPage
    @State private var reset = false
    @State private var clear = false
    @State private var refreshed = false
    @State private var failed = false

    var body: some View {
        Form {
            switch page {
            case .general:
                Section {
                    Toggle("关窗后在程序坞中保留图标", isOn: $board.defaults.keepDock)
                    Toggle("在程序坞显示传输进度", isOn: $board.defaults.dockProgress)
                    Toggle("复制成功时播放提示音", isOn: $board.defaults.sound)
                } footer: {
                    Text("关窗后任务继续。点击菜单栏的双页图标查看进度或退出 AstrCopy。")
                }
                Section {
                    Picker("同时运行", selection: Binding(get: { board.parallelism }, set: board.setParallelism)) {
                        ForEach(1...4, id: \.self) { n in Text("\(n) 个任务").tag(n) }
                    }
                } footer: {
                    Text("有读写冲突的任务会自动排队。降低上限不会打断正在运行的传输。")
                }
                Section {
                    Button("恢复默认设置…") { reset = true }
                        .confirmationDialog("恢复所有设置？已有任务和历史记录将保留。", isPresented: $reset, titleVisibility: .visible)
                    {
                        Button("恢复默认设置") {
                            board.defaults = Preferences()
                            board.setParallelism(2)
                        }
                        Button("取消", role: .cancel) {}
                    }
                }
            case .transfers:
                Section {
                    Picker("遇到同名文件", selection: $board.defaults.collision) {
                        ForEach([Transfer.Collision.ask, .keep, .skip], id: \.self) { v in Text(v.rawValue).tag(v) }
                    }
                    VerificationPicker(title: "复制校验", selection: $board.defaults.copyVerification)
                    VerificationPicker(title: "移动校验", selection: $board.defaults.moveVerification)
                    Picker("复制限速", selection: $board.defaults.limitMiB) {
                        ForEach(Preferences.limits, id: \.self) { n in
                            Text(n == 0 ? "不限速" : "\(n) MiB/s").tag(n)
                        }
                    }
                } header: {
                    Text("新建任务的默认选项")
                } footer: {
                    Text("已有文件的任务保留原设置。移动默认严格校验，选择不校验或仅比较大小时，无法发现等长的数据损坏。")
                }
                Section {
                    Toggle("保留文件修改时间", isOn: $board.defaults.keepDate)
                    Toggle("保留 POSIX 读写执行权限", isOn: $board.defaults.keepPermissions)
                    Toggle("复制扩展属性与 Finder 标签", isOn: $board.defaults.keepXattrs)
                    Toggle("传输时防止电脑空闲睡眠", isOn: $board.defaults.stayAwake)
                    Toggle("全部复制成功后自动关窗", isOn: $board.defaults.closeOnSuccess)
                }
            case .finder:
                Section {
                    Label("Finder 右键菜单", systemImage: "cursorarrow.click.2").font(.headline)
                    Text("选中文件或文件夹，右键选择「服务 → AstrCopy…」。拖入目标文件夹后，由你确认开始。")
                    if let date = board.lastServiceUse {
                        LabeledContent("上次收到服务请求") { Text(date, format: .dateTime.month().day().hour().minute()) }
                    }
                }
                Section {
                    Text("在「系统设置 → 键盘 → 键盘快捷键 → 服务」中展开「文件和文件夹」，勾选「AstrCopy…」。也可以在此设置快捷键。")
                    Button("打开系统键盘设置…", systemImage: "arrow.up.forward.app", action: openKeyboard)
                    if failed { Text("无法打开系统设置，请按上方路径手动打开。").foregroundStyle(.orange) }
                    Button("刷新服务列表", systemImage: "arrow.clockwise") {
                        NSUpdateDynamicServices()
                        refreshed = true
                    }
                    if refreshed { Text("已请求系统刷新，请重新打开 Finder 右键菜单。").foregroundStyle(.secondary) }
                } header: {
                    Text("启用或关闭")
                } footer: {
                    Text("AstrCopy 使用 macOS 服务，由系统管理勾选状态。无需在「登录项与扩展」中添加 Finder 扩展。")
                }
            case .data:
                Section {
                    Toggle("记住最近的目标文件夹", isOn: $board.defaults.rememberTargets)
                    Button("清空最近位置（\(board.recent.count)）", action: board.clearRecent)
                        .disabled(board.recent.isEmpty)
                } footer: {
                    Text("仅在此 Mac 上记录最近 6 个目标，关闭后会清空列表。")
                }
                Section {
                    LabeledContent("历史记录", value: "\(board.history.count) 项")
                    Button("清空历史记录…", role: .destructive) { clear = true }
                        .disabled(board.busy || board.history.isEmpty)
                        .confirmationDialog(
                            "清空本机历史和复查清单？待确认的移动将保留来源，之后无法继续清理。", isPresented: $clear, titleVisibility: .visible
                        ) {
                            Button("清空记录", role: .destructive, action: board.clearHistory)
                            Button("取消", role: .cancel) {}
                        }
                } footer: {
                    Text("不会删除已复制的文件。传输期间暂时无法清空历史。")
                }
            case .about:
                Section {
                    HStack(spacing: 16) {
                        Image(nsImage: NSApplication.shared.applicationIconImage).resizable()
                            .frame(width: 76, height: 76)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("AstrCopy").font(.title2.bold())
                            Text("版本 \(version) · MIT License").foregroundStyle(.secondary)
                        }
                    }
                    Link("查看 GitHub 仓库", destination: URL(string: "https://github.com/KKKKeybird/AstrCopy")!)
                    Link("检查发布版本", destination: URL(string: "https://github.com/KKKKeybird/AstrCopy/releases")!)
                    Link("反馈问题", destination: URL(string: "https://github.com/KKKKeybird/AstrCopy/issues/new")!)
                }
                Section("Homebrew 更新") {
                    Text("退出 AstrCopy 后，在终端中运行")
                    Text("brew upgrade --cask KKKKeybird/tap/astrcopy").font(.body.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped).frame(width: 540, height: 424)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String ?? "预览") + " ("
            + (info?["CFBundleVersion"] as? String ?? "–") + ")"
    }

    private func openKeyboard() {
        failed = !NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }
}
