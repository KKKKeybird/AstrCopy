import SwiftUI
import UniformTypeIdentifiers

struct ReportView: View {
    let job: Transfer
    let storage: URL
    var counts: [String: Int]? = nil
    @State var filter: ResultRow.Status?
    @State private var action: ResultRow.Action?
    @State private var search = ""
    @State private var loading = false
    @State private var pages: [Int64] = [0]
    @State private var rows: [ResultRow] = []
    @State private var message: String?
    @State private var exporting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("文件日志").font(.headline)
                Spacer()
                Picker("筛选", selection: $filter) {
                    Text("全部").tag(ResultRow.Status?.none)
                    ForEach(job.verificationMode.statuses, id: \.self) { status in
                        Text(status.rawValue).tag(Optional(status))
                    }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .onChange(of: filter) { pages = [0] }
            }
            if let counts {
                HStack {
                    ForEach(ResultRow.Action.allCases, id: \.self) { item in
                        if let n = counts[item.rawValue], n > 0 {
                            Button("\(item.rawValue) \(n)") {
                                filter = nil
                                action = action == item ? nil : item
                            }
                            .buttonStyle(.borderless).fontWeight(action == item ? .bold : .regular)
                        }
                    }
                    Spacer()
                }
            }
            HStack {
                TextField("搜索来源、目标或原因", text: $search).textFieldStyle(.roundedBorder)
                    .onChange(of: search) { pages = [0] }
                Picker("操作", selection: $action) {
                    Text("全部").tag(ResultRow.Action?.none)
                    ForEach(ResultRow.Action.allCases, id: \.self) { item in Text(item.rawValue).tag(Optional(item))
                    }
                }
                .fixedSize().onChange(of: action) { pages = [0] }
            }
            List(Array(rows.prefix(100))) { row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        if row.finalAction.rawValue != row.status.rawValue {
                            Text(row.finalAction.rawValue).fontWeight(.semibold)
                        }
                        Text(row.source).lineLimit(1).truncationMode(.middle).help(row.source)
                        Spacer()
                        Text(Display.bytes(row.size)).foregroundStyle(.secondary).monospacedDigit()
                        Text(row.status.rawValue).foregroundStyle(row.status == .failed ? Color.orange : .secondary)
                    }
                    if let target = row.target {
                        Text("→ " + target).lineLimit(1).truncationMode(.middle).help(target)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        if row.sourceRemoved == true { Text("来源已移除") }
                        if let time = row.completedAt {
                            Text(time, format: .dateTime.month().day().hour().minute().second())
                        }
                        if let reused = row.reusedBytes, reused > 0 { Text("复用 " + Display.bytes(reused)) }
                        if let mode = row.verification, row.status != .failed && row.status != .skipped {
                            Text(mode.title)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if let digest = row.sha256 {
                        Text(digest).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    if row.status != .copied || row.message != "SHA-256 一致" {
                        Text(row.message).foregroundStyle(.secondary)
                    }
                }
                .textSelection(.enabled).padding(.vertical, 4)
                .contextMenu { ResultActions(row: row) }
            }
            .listStyle(.inset)
            .overlay {
                if loading { ProgressView() } else if rows.isEmpty { Text("没有符合条件的项目").foregroundStyle(.secondary) }
            }
            .task(id: "\(filter?.rawValue ?? "")-\(pages.last ?? 0)-\(action?.rawValue ?? "")-\(search)") {
                await load()
            }
            if let message { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Button("上一页") { pages.removeLast() }.disabled(pages.count <= 1 || loading)
                Text("第 \(pages.count) 页").monospacedDigit()
                Button("下一页") { if rows.count > 100 { pages.append(rows[99].id) } }
                    .disabled(rows.count < 101 || loading)
                Spacer()
                Menu("导出…") {
                    if filter != nil || action != nil || !search.isEmpty {
                        Button("当前筛选 · JSON…") { export(.json, filtered: true) }
                            .disabled(rows.isEmpty || loading)
                    }
                    Button("所有结果 · JSON…") { export(.json) }
                    if job.verificationMode.readsContent { Button("已校验文件 · SHA-256…") { export(.sha256) } }
                }
                .fixedSize().disabled(exporting)
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(minWidth: 580, idealWidth: 720, minHeight: 400, idealHeight: 480)
    }

    private func load() async {
        do {
            loading = true
            if !search.isEmpty { try await Task.sleep(for: .milliseconds(170)) }
            let page = try await Results.load(
                job, storage: storage, status: filter, after: pages.last ?? 0, action: action, search: search)
            guard !Task.isCancelled else { return }
            loading = false
            rows = page
            message = nil
        } catch {
            guard !Task.isCancelled else { return }
            loading = false
            rows = []
            message = error.localizedDescription
        }
    }

    private func export(_ format: Results.Format, filtered: Bool = false) {
        let selection =
            filtered
            ? Results.Filter(
                status: filter, action: action,
                search: search.trimmingCharacters(in: .whitespacesAndNewlines)) : Results.Filter()
        let panel = NSSavePanel()
        panel.allowedContentTypes = format == .json ? [.json] : [UTType(filenameExtension: "sha256") ?? .data]
        panel.nameFieldStringValue =
            "AstrCopy-" + String(job.id.uuidString.prefix(8)) + (format == .json ? ".json" : ".sha256")
        panel.message =
            format == .json
            ? "报告包含完整文件路径。请选择一个新的文件名。"
            : "清单只包含已校验的文件。校验时请在复制目标目录运行 shasum -a 256 -c 清单路径。"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            exporting = true
            Task {
                defer { exporting = false }
                do {
                    try await Results.export(job, storage: storage, to: url, format: format, filter: selection)
                    message = "已导出至 " + url.path
                } catch {
                    message = "导出失败 · " + error.localizedDescription
                }
            }
        }
    }
}
