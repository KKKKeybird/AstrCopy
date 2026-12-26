import Foundation

struct Conflict: Sendable {
    let name: String
    let folder: Bool
    let source: Fingerprint
    let target: Fingerprint
    let canMerge: Bool
    let canReplace: Bool

    func allows(_ action: Transfer.Collision) -> Bool {
        if action == .merge { return canMerge }
        if action.replaces { return canReplace }
        return action == .skip || action == .keep
    }
}

extension CopyWorker {
    struct Selection {
        let name: String
        var existing: Fingerprint?
        var merge = false
        var change: [Int]?
    }

    func select(_ item: PlanItem, dir: Int32, allowReplace: Bool = true) async throws -> Selection? {
        skipReason = "已跳过重名项目"
        let name = item.url.lastPathComponent
        guard let old = try Disk.at(dir, name) else { return Selection(name: name) }
        let target = Fingerprint(old)
        let bothFolders = item.folder && old.st_mode & S_IFMT == S_IFDIR
        let canReplace =
            allowReplace && !item.folder && job.direct != true && old.st_mode & S_IFMT == S_IFREG
            && old.st_nlink == 1 && target.id != item.stamp.mounted(on: locations.sources[item.root].root.device).id
        let conflict = Conflict(
            name: name, folder: item.folder, source: item.stamp, target: target, canMerge: bothFolders,
            canReplace: canReplace)
        var choice = job.collision
        if bothFolders && (job.mergeFolders == true || choice.replaces) { choice = .merge }
        if choice == .ask {
            activityOff()
            progress.stage = "等待同名处理"
            send(force: true)
            choice = await ask(conflict)
            activityOn()
            try Task.checkCancellation()
        }
        guard conflict.allows(choice) else { throw CopyIssue("无法安全替换此项目，已保留目标。") }
        if choice == .skip { return nil }
        if choice == .merge { return Selection(name: name, existing: target, merge: true) }
        if choice.replaces {
            if choice == .newer && (item.stamp.seconds, item.stamp.nanos) <= (target.seconds, target.nanos) {
                skipReason += " · 来源不比目标新"
                return nil
            }
            if choice == .differentSize && item.bytes == target.size {
                skipReason += " · 大小相同"
                return nil
            }
            if choice == .larger && item.bytes <= target.size {
                skipReason += " · 来源不比目标大"
                return nil
            }
            let owner: [Int64]? = try journal.get("output/\(target.id.inode)")
            guard owner == nil else { throw CopyIssue("本任务已有同名输出，未覆盖。") }
            return Selection(
                name: name, existing: target, change: [old.st_ctimespec.tv_sec, old.st_ctimespec.tv_nsec])
        }
        let ext = item.folder ? "" : item.url.pathExtension
        let base = ext.isEmpty ? name : item.url.deletingPathExtension().lastPathComponent
        for n in 2...10000 {
            let candidate = base + " " + String(n) + (ext.isEmpty ? "" : "." + ext)
            if try Disk.at(dir, candidate) == nil { return Selection(name: candidate) }
        }
        throw CopyIssue("没有可用的新文件名")
    }

    // The staged file now contains the old version. A crash after the
    // exchange can safely resume this step by inspecting both identities.
    func finishExchange(_ entry: Receipt, dir: Int32) throws {
        guard let previous = entry.replaced, let old = try Disk.at(dir, entry.temporary) else { return }
        guard Fingerprint(old) == previous, old.st_nlink == 1,
            let output = try Disk.at(dir, entry.name), Fingerprint(output) == entry.published
        else {
            throw CopyIssue("交换时文件发生变化，已保留两份。请检查 " + entry.temporary)
        }
        if let backup = entry.backup {
            try Disk.check(renameatx_np(dir, entry.temporary, dir, backup, UInt32(RENAME_EXCL)))
        } else {
            try Disk.check(unlinkat(dir, entry.temporary, 0))
        }
    }
}
