import Foundation

extension ResultRow {
    func relativeTarget(under root: String) throws -> String {
        let prefix = root == "/" ? root : root + "/"
        guard let target, target.utf8.starts(with: prefix.utf8) else {
            throw CopyIssue("目标记录超出本次任务的目录。")
        }
        let relative = String(decoding: target.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
        guard !relative.isEmpty, !relative.utf8.contains(0),
            relative.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw CopyIssue("目标记录包含无效的相对路径。") }
        return relative
    }
}

enum Results {
    enum Format: Sendable { case json, sha256 }

    struct Filter: Sendable {
        var status: ResultRow.Status?
        var action: ResultRow.Action?
        var search = ""

        func matches(_ row: ResultRow) -> Bool {
            if let status, row.status != status { return false }
            if let action, row.finalAction != action { return false }
            return search.isEmpty
                || [row.source, row.target ?? "", row.message]
                    .contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    @concurrent
    static func snapshot(_ job: Transfer, storage: URL) async -> ProgressInfo? {
        guard let db = try? Journal(job.url(in: storage, suffix: ".sqlite"), readOnly: true) else { return nil }
        return try? db.get("lastProgress")
    }

    @concurrent
    static func load(
        _ job: Transfer, storage: URL, status: ResultRow.Status?,
        after: Int64, action: ResultRow.Action? = nil, search: String = ""
    ) async throws -> [ResultRow] {
        let db = try Journal(job.url(in: storage, suffix: ".sqlite"), readOnly: true)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if action == nil && query.isEmpty { return try db.results(status: status, after: after, limit: 101) }
        let filter = Filter(status: status, action: action, search: query)
        var items: [ResultRow] = []
        var cursor = after
        try db.exec("BEGIN")
        defer { try? db.exec("ROLLBACK") }
        while items.count < 101 {
            try Task.checkCancellation()
            let page = try db.results(status: status, after: cursor, limit: 256)
            for row in page {
                guard filter.matches(row) else { continue }
                items.append(row)
                if items.count == 101 { break }
            }
            guard let last = page.last, page.count == 256 else { break }
            cursor = last.id
        }
        return items
    }

    /// Export only after explicitly choosing a path. Refuse replacement even
    /// if an existing path appeared between the save panel and this call.
    @concurrent
    static func export(
        _ job: Transfer, storage: URL, to url: URL, format: Format = .json, filter: Filter = Filter()
    ) async throws {
        let db = try Journal(job.url(in: storage, suffix: ".sqlite"), readOnly: true)
        let folder = try Disk.canonical(url.deletingLastPathComponent())
        guard try Disk.canPublishAtomically(folder) else {
            throw CopyIssue("报告需要排他改名支持，请选用本地 APFS 目录。")
        }
        let directory = try Disk.directory(folder)
        defer { close(directory) }
        let name = ".safecopy-report-" + UUID().uuidString
        let fd = openat(directory, name, O_CREAT | O_WRONLY | O_EXCL | O_CLOEXEC, 0o600)
        try Disk.check(fd)
        defer { close(fd) }
        let stamp = FileID(try Disk.info(fd))
        do {
            try writeReport(db, root: job.destination.path, fd: fd, format: format, filter: filter)
            try Disk.check(fsync(fd))
            guard let final = try Disk.at(directory, name), FileID(final) == stamp else {
                throw CopyIssue("报告临时文件已变化")
            }
            try Disk.check(renameatx_np(directory, name, directory, url.lastPathComponent, UInt32(RENAME_EXCL)))
        } catch {
            if let partial = try? Disk.at(directory, name), FileID(partial) == stamp {
                unlinkat(directory, name, 0)
            }
            throw error
        }
    }

    private static func writeReport(_ db: Journal, root: String, fd: Int32, format: Format, filter: Filter) throws {
        var id: Int64 = 0
        var hasRows = false
        var offset: Int64 = 0
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        // Use one snapshot, so a live job cannot change a previous page while exporting.
        try db.exec("BEGIN")
        defer { try? db.exec("ROLLBACK") }
        while true {
            try Task.checkCancellation()
            let rows = try db.results(status: format == .sha256 ? .copied : filter.status, after: id)
            if rows.isEmpty { break }
            var buffer = Data()
            for row in rows {
                id = row.id
                guard filter.matches(row) else { continue }
                switch format {
                case .json:
                    buffer.append(contentsOf: (!hasRows ? "[\n" : ",\n").utf8)
                    buffer.append(try encoder.encode(row))
                case .sha256:
                    let relative = try row.relativeTarget(under: root)
                    guard let digest = row.sha256, digest.count == 64, digest.allSatisfy(\.isHexDigit),
                        !relative.contains("\n"), !relative.contains("\r"), !relative.contains("\\")
                    else {
                        throw CopyIssue("有文件名无法安全写入校验清单，请改为导出 JSON。")
                    }
                    buffer.append(contentsOf: "\(digest)  ./\(relative)\n".utf8)
                }
                hasRows = true
            }
            if buffer.isEmpty { continue }
            try Disk.write(buffer, to: fd, at: offset)
            offset += Int64(buffer.count)
        }
        if format == .json {
            try Disk.write(Data((!hasRows ? "[]\n" : "\n]\n").utf8), to: fd, at: offset)
        } else if !hasRows {
            throw CopyIssue("没有已校验的文件。")
        }
    }
}
