import Foundation

enum Results {
    @concurrent
    static func load(_ job: Transfer, storage: URL, status: ResultRow.Status?,
                     after: Int64) async throws -> [ResultRow] {
        let db = try Journal(job.url(in: storage, suffix: ".sqlite"), readOnly: true)
        return try db.results(status: status, after: after, limit: 101)
    }

    /// Export only after explicitly choosing a path. Refuse replacement even
    /// if an existing path appeared between the save panel and this call.
    @concurrent
    static func export(_ job: Transfer, storage: URL, to url: URL) async throws {
        let db = try Journal(job.url(in: storage, suffix: ".sqlite"), readOnly: true)
        let directory = try Disk.directory(Disk.canonical(url.deletingLastPathComponent()))
        defer { close(directory) }
        let name = ".safecopy-report-" + UUID().uuidString
        let fd = openat(directory, name, O_CREAT | O_WRONLY | O_EXCL | O_CLOEXEC, 0o600)
        try Disk.check(fd)
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        defer { close(fd) }
        let stamp = FileID(try Disk.info(fd))
        do {
            try handle.write(contentsOf: Data("[\n".utf8))
            var id: Int64 = 0
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
            while true {
                try Task.checkCancellation()
                let rows = try db.results(after: id)
                if rows.isEmpty { break }
                var buffer = Data()
                for row in rows {
                    if id > 0 { buffer.append(contentsOf: ",\n".utf8) }
                    buffer.append(try encoder.encode(row))
                    id = row.id
                }
                try handle.write(contentsOf: buffer)
            }
            try handle.write(contentsOf: Data("\n]\n".utf8))
            try handle.synchronize()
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
}
