import SwiftUI
import UniformTypeIdentifiers

struct ReportView: View {
    let job: Transfer
    let storage: URL
    @State var filter: ResultRow.Status?
    @State private var pages: [Int64] = [0]
    @State private var rows: [ResultRow] = []
    @State private var message: String?
    @State private var exporting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("传输明细").font(.headline)
                Spacer()
                Picker("筛选", selection: $filter) {
                    Text("全部").tag(ResultRow.Status?.none)
                    ForEach(ResultRow.Status.allCases, id: \.self) { status in
                        Text(status.rawValue).tag(Optional(status))
                    }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .onChange(of: filter) { pages = [0] }
            }
            List(Array(rows.prefix(100))) { row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(row.source).lineLimit(1).truncationMode(.middle).help(row.source)
                        Spacer()
                        Text(Display.bytes(row.size)).foregroundStyle(.secondary).monospacedDigit()
                        Text(row.status.rawValue).foregroundStyle(row.status == .failed ? Color.orange : .secondary)
                    }
                    if let target = row.target {
                        Text("→ " + target).lineLimit(1).truncationMode(.middle).help(target)
                            .foregroundStyle(.secondary)
                    }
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
            .overlay { if rows.isEmpty { Text("没有符合条件的项目").foregroundStyle(.secondary) } }
            .task(id: "\(filter?.rawValue ?? "")-\(pages.last ?? 0)") { await load() }
            if let message { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Button("上一页") { pages.removeLast() }.disabled(pages.count <= 1)
                Text("第 \(pages.count) 页").monospacedDigit()
                Button("下一页") { if rows.count > 100 { pages.append(rows[99].id) } }.disabled(rows.count < 101)
                Spacer()
                Menu("导出…") {
                    Button("所有结果 · JSON…") { export(.json) }
                    Button("已校验文件 · SHA-256…") { export(.sha256) }
                }
                .fixedSize().disabled(exporting)
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 630, height: 440)
    }

    private func load() async {
        do {
            let page = try await Results.load(job, storage: storage, status: filter, after: pages.last ?? 0)
            guard !Task.isCancelled else { return }
            rows = page
            message = nil
        } catch {
            rows = []
            message = error.localizedDescription
        }
    }

    private func export(_ format: Results.Format) {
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
                    try await Results.export(job, storage: storage, to: url, format: format)
                    message = "已导出至 " + url.path
                } catch {
                    message = "导出失败 · " + error.localizedDescription
                }
            }
        }
    }
}
