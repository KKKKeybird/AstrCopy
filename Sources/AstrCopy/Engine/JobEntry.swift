import Foundation

extension CopyWorker {
    func visit(_ item: PlanItem, parent: Destination, stack: inout [Destination]) async throws {
        progress.path = item.url.path
        progress.currentBytes = 0
        progress.currentSize = item.bytes
        if let blocked = parent.blocked {
            if item.folder { stack.append(parent) } else { try record(item, .skipped, blocked, action: .ignored) }
            return
        }
        let next: Destination?
        do {
            next = try await process(item, in: parent)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if error is CloudWait || TransferFailure.shouldStop(error, external: locations.usesExternalStorage) {
                throw error
            }
            if item.folder {
                stack.append(Destination(url: parent.url, id: parent.id, blocked: "上级目录无法复制"))
            }
            try record(
                item, .failed, error.localizedDescription, action: item.unsupported == nil ? .failed : .ignored)
            return
        }
        if let next, item.folder { stack.append(next) }
    }

    private func process(_ item: PlanItem, in parent: Destination) async throws -> Destination? {
        if let reason = item.unsupported { throw CopyIssue(reason) }
        if let prior = try journal.priorResult(item.id), prior.status == .skipped,
            prior.message.hasPrefix("已跳过重名项目")
        {
            try record(item, .skipped, prior.message, at: prior.target.map { URL(filePath: $0) })
            return item.folder ? Destination(url: parent.url, id: parent.id, blocked: "已跳过所在文件夹") : nil
        }
        let currentSource = item.stamp.mounted(on: locations.sources[item.root].root.device)
        let sourceInfo = try Disk.info(item.url)
        guard Fingerprint(sourceInfo) == currentSource else {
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
            entry.replaced = saved.replaced?.mounted(on: parent.id.device)
            if !item.folder, entry.replaced == nil, job.direct != true, let existing = try Disk.at(dir, entry.name),
                FileID(existing) != entry.created, let partial = try Disk.at(dir, entry.temporary),
                FileID(partial) == entry.created, partial.st_nlink == 1, partial.st_mode & S_IFMT == S_IFREG
            {
                // Another application won the name while our verified file was
                // waiting for commit. Offer the same non-destructive choices.
                guard let replacement = try await select(item, dir: dir, allowReplace: false) else {
                    guard let owned = try Disk.at(dir, entry.temporary),
                        FileID(owned) == entry.created, owned.st_nlink == 1
                    else {
                        throw CopyIssue("临时文件身份发生变化，已保留")
                    }
                    try Disk.check(unlinkat(dir, entry.temporary, 0))
                    try record(
                        item, .skipped, skipReason, at: parent.url.appending(component: item.url.lastPathComponent))
                    return nil
                }
                entry.name = replacement.name
                try journal.put(item.key, entry)
            }
        } else {
            guard let selection = try await select(item, dir: dir) else {
                try record(
                    item, .skipped, skipReason, at: parent.url.appending(component: item.url.lastPathComponent))
                if item.folder { return Destination(url: parent.url, id: parent.id, blocked: "已跳过所在文件夹") }
                return nil
            }
            entry = Receipt(
                source: item.stamp, parent: parent.id, name: selection.name,
                temporary: ".safecopy-" + UUID().uuidString + ".part")
            if selection.merge {
                entry.created = selection.existing?.id
                entry.merged = true
            } else if let old = selection.existing {
                entry.replaced = old
                entry.replacedChange = selection.change
                if job.keepPrevious != false {
                    let suffix = String(UUID().uuidString.prefix(8))
                    let ext = item.url.pathExtension
                    let base = ext.isEmpty ? selection.name : item.url.deletingPathExtension().lastPathComponent
                    entry.backup =
                        String(base.prefix(42)) + "（旧版 " + suffix + "）"
                        + (ext.isEmpty ? "" : "." + String(ext.prefix(12)))
                }
            }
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
            guard FileID(existing).device == parent.id.device else { throw CopyIssue("不能进入目标中的嵌套挂载点") }
            if entry.merged == true {
                guard
                    !job.sources.contains(where: {
                        ($0.path.lowercased() + "/").hasPrefix(target.path.lowercased() + "/")
                    })
                else {
                    throw CopyIssue("不能合并到包含来源的文件夹")
                }
                guard try target.resourceValues(forKeys: [.isPackageKey]).isPackage != true else {
                    throw CopyIssue("不能合并到文件包")
                }
                try journal.clearResult(item.id)
            }
            return Destination(url: target, id: FileID(existing), source: entry.merged == true ? nil : item)
        }
        let reused = progress.reused
        let before = progress.written
        try await copy(
            item.url, dir: dir, entry: &entry, key: item.key, options: job, expected: currentSource,
            itemID: item.id, dataless: CloudFiles.isPlaceholder(sourceInfo),
            cloud: locations.sources[item.root].cloud
        )
        if let created = entry.created, job.collision.replaces || job.collision == .ask {
            try journal.put("output/\(created.inode)", [item.id])
        }
        var message = progress.written == before && item.bytes > 0 ? "已复用" : "SHA-256 一致"
        if job.verificationMode == .unchecked { message = "已写入，未校验内容" }
        if job.verificationMode == .size {
            guard let output = try Disk.at(dir, entry.name), FileID(output) == entry.created,
                output.st_size == (try Disk.info(item.url)).st_size, output.st_size == item.bytes
            else { throw CopyIssue("来源与目标大小不符") }
            message = "仅校验大小，字节数一致"
        }
        if entry.replaced != nil {
            message = entry.backup.map { "已覆盖，旧版保存在同目录 · " + $0 } ?? "已覆盖"
        }
        let action: ResultRow.Action =
            entry.replaced != nil ? .replaced : (entry.name == item.url.lastPathComponent ? .added : .renamed)
        try record(
            item, job.verificationMode.status, message, at: target, hash: entry.sha256,
            action: action, reused: progress.reused - reused)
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
            try Metadata.apply(from: src, to: target, options: job)
            if job.keepPermissions == true { try Metadata.permissions(from: src, to: target) }
            try journal.clearResult(item.id)
        } catch {
            if error is CloudWait || TransferFailure.shouldStop(error, external: locations.usesExternalStorage) {
                throw error
            }
            try record(item, .failed, error.localizedDescription)
        }
    }

}
