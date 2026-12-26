import Foundation

extension CopyWorker {
    func visit(_ item: PlanItem, parent: Destination, stack: inout [Destination]) async throws {
        progress.path = item.url.path
        progress.currentBytes = 0
        progress.currentSize = item.bytes
        if let blocked = parent.blocked {
            if item.folder { stack.append(parent) } else { try record(item, .skipped, blocked) }
            return
        }
        let next: Destination?
        do {
            next = try await process(item, in: parent)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if TransferFailure.shouldStop(error, external: locations.usesExternalStorage) { throw error }
            if item.folder {
                stack.append(Destination(url: parent.url, id: parent.id, blocked: "上级目录无法复制"))
            }
            try record(item, .failed, error.localizedDescription)
            return
        }
        if let next, item.folder { stack.append(next) }
    }

    private func process(_ item: PlanItem, in parent: Destination) async throws -> Destination? {
        if let reason = item.unsupported { throw CopyIssue(reason) }
        if let prior = try journal.priorResult(item.id), prior.status == .skipped,
            prior.message == "已跳过重名项目"
        {
            try record(item, .skipped, prior.message)
            return item.folder ? Destination(url: parent.url, id: parent.id, blocked: "已跳过所在文件夹") : nil
        }
        let currentSource = item.stamp.mounted(on: locations.sources[item.root].root.device)
        guard try Fingerprint(Disk.info(item.url)) == currentSource else {
            throw CopyIssue("来源已更改，请检查后另建任务")
        }
        let dir = try Disk.directory(parent.url)
        defer { close(dir) }
        guard try FileID(Disk.info(dir)) == parent.id else { throw CopyIssue("目标目录已被替换") }
        var entry: Receipt
        if let saved: Receipt = try journal.get(item.key) {
            try saved.validate()
            guard saved.source == item.stamp,
                saved.parent.mounted(on: parent.id.device) == parent.id
            else {
                throw CopyIssue("源或目标目录身份已变化")
            }
            entry = saved
            entry.created = saved.created?.mounted(on: parent.id.device)
            entry.published = saved.published?.mounted(on: parent.id.device)
            if !item.folder, job.direct != true, let existing = try Disk.at(dir, entry.name),
                FileID(existing) != entry.created, let partial = try Disk.at(dir, entry.temporary),
                FileID(partial) == entry.created, partial.st_nlink == 1, partial.st_mode & S_IFMT == S_IFREG
            {
                // Another application won the name while our verified file was
                // waiting for commit. Offer the same non-destructive choices.
                guard let replacement = try await chooseName(item, dir: dir) else {
                    guard let owned = try Disk.at(dir, entry.temporary),
                        FileID(owned) == entry.created, owned.st_nlink == 1
                    else {
                        throw CopyIssue("临时文件身份发生变化，已保留")
                    }
                    try Disk.check(unlinkat(dir, entry.temporary, 0))
                    try record(item, .skipped, "已跳过重名项目")
                    return nil
                }
                entry.name = replacement
                try journal.put(item.key, entry)
            }
        } else {
            guard let name = try await chooseName(item, dir: dir) else {
                try record(item, .skipped, "已跳过重名项目")
                if item.folder { return Destination(url: parent.url, id: parent.id, blocked: "已跳过所在文件夹") }
                return nil
            }
            entry = Receipt(
                source: item.stamp, parent: parent.id, name: name,
                temporary: ".safecopy-" + UUID().uuidString + ".part")
            try entry.validate()
            try journal.put(item.key, entry)
        }

        try Task.checkCancellation()
        let target = parent.url.appending(
            component: entry.name, directoryHint: item.folder ? .isDirectory : .notDirectory)
        if item.folder {
            if entry.created == nil {
                try Disk.check(mkdirat(dir, entry.name, 0o700))
                guard let created = try Disk.at(dir, entry.name) else { throw CopyIssue("新建目录不可用") }
                entry.created = FileID(created)
                try journal.put(item.key, entry)
            }
            guard let existing = try Disk.at(dir, entry.name),
                existing.st_mode & S_IFMT == S_IFDIR, FileID(existing) == entry.created
            else {
                throw CopyIssue("目标文件夹已变化")
            }
            return Destination(url: target, id: FileID(existing), source: item)
        }
        let before = progress.written
        try await copy(
            item.url, dir: dir, entry: &entry, key: item.key, options: job, expected: currentSource, itemID: item.id
        )
        let message = progress.written == before && item.bytes > 0 ? "已复用" : "SHA-256 一致"
        try record(item, .copied, message, at: target, hash: entry.sha256)
        return nil
    }

    func finishDirectory(_ folder: Destination) throws {
        guard let item = folder.source, folder.blocked == nil else { return }
        try Task.checkCancellation()
        do {
            let src = try Disk.directory(item.url)
            defer { close(src) }
            let target = try Disk.directory(folder.url)
            defer { close(target) }
            let s = try Disk.info(src)
            let expected = item.stamp.mounted(on: locations.sources[item.root].root.device)
            guard Fingerprint(s) == expected, try FileID(Disk.info(target)) == folder.id else {
                throw CopyIssue("目录在传输过程中发生变化，请检查")
            }
            try Metadata.apply(from: src, to: target, keepDate: job.keepDate)
            try journal.clearResult(item.id)
        } catch {
            if TransferFailure.shouldStop(error, external: locations.usesExternalStorage) { throw error }
            try record(item, .failed, error.localizedDescription)
        }
    }

    private func chooseName(_ item: PlanItem, dir: Int32) async throws -> String? {
        let url = item.url
        let name = url.lastPathComponent
        if try Disk.at(dir, name) == nil { return name }
        var choice = job.collision
        if choice == .ask {
            activityOff()
            progress.stage = "等待同名处理"
            send(force: true)
            choice = await ask(name)
            activityOn()
            try Task.checkCancellation()
        }
        guard choice == .keep else { return nil }
        let ext = item.folder ? "" : url.pathExtension
        let base = ext.isEmpty ? name : url.deletingPathExtension().lastPathComponent
        for n in 2...10000 {
            let candidate = base + " " + String(n) + (ext.isEmpty ? "" : "." + ext)
            if try Disk.at(dir, candidate) == nil { return candidate }
        }
        throw CopyIssue("没有可用的新文件名")
    }
}
