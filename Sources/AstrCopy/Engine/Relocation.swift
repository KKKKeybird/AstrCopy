import Foundation

extension Transfer {
    /// A user may point to the original item under a different mount path.
    /// File/volume identity remains mandatory. Validate both sides again
    /// when starting so they can also be reconnected in either order.
    @concurrent
    func confirmedTarget(_ url: URL) async throws -> Self {
        guard let locations else { throw CopyIssue("缺少原任务的目标信息。") }
        let target = try Disk.canonical(url)
        let endpoint = try Endpoint.read(target)
        guard try Disk.info(target).st_mode & S_IFMT == S_IFDIR,
            locations.target.matches(endpoint, readOnly: true)
        else {
            throw CopyIssue("请选择原目标文件夹。磁盘、共享或目录身份不符，已保留原位置。")
        }
        var next = self
        next.destination = target
        next.locations = Locations(target: endpoint, sources: locations.sources)
        return next
    }

    var sourceParents: [URL] {
        var seen = Set<Data>()
        return sources.map { $0.deletingLastPathComponent() }
            .filter { seen.insert(Data($0.path.utf8)).inserted }
    }

    @concurrent
    func confirmedSources(from parent: URL, in folder: URL) async throws -> Self {
        guard let locations, locations.sources.count == sources.count else {
            throw CopyIssue("缺少原任务的来源信息。")
        }
        let chosen = try Disk.canonical(folder)
        guard try Disk.info(chosen).st_mode & S_IFMT == S_IFDIR else { throw CopyIssue("请选择原来源所在的文件夹。") }
        var next = self
        var endpoints = locations.sources
        var matched = false
        for (n, source) in sources.enumerated() {
            try Task.checkCancellation()
            guard source.deletingLastPathComponent().path.utf8.elementsEqual(parent.path.utf8) else { continue }
            let candidate = chosen.appending(component: source.lastPathComponent, directoryHint: .notDirectory)
            let resolved = try Disk.canonical(candidate)
            let endpoint = try Endpoint.read(resolved)
            guard resolved.lastPathComponent.utf8.elementsEqual(source.lastPathComponent.utf8),
                locations.sources[n].matches(endpoint, readOnly: true)
            else {
                throw CopyIssue("未找到原来的「\(source.lastPathComponent)」，已保留原位置。请检查设备和文件夹。")
            }
            next.sources[n] = resolved
            endpoints[n] = endpoint
            matched = true
        }
        guard matched else { throw CopyIssue("此位置不在原任务中。") }
        next.locations = Locations(target: locations.target, sources: endpoints)
        return next
    }

    @concurrent
    func saveRelocation(in storage: URL) async throws {
        let lease = try JobLease(self, storage: storage)
        defer { withExtendedLifetime(lease) {} }
        let record = url(in: storage, suffix: ".json")
        guard FileManager.default.fileExists(atPath: record.path),
            !FileManager.default.fileExists(atPath: url(in: storage, suffix: ".done").path)
        else { throw CopyIssue("原任务已结束，无法更改位置。") }
        try Task.checkCancellation()
        try save(in: storage)
    }
}

/// The SQLite inventory is immutable. Carry its original root across page
/// boundaries and reconstruct descendants under the confirmed source.
/// Receipts and block hashes stay keyed by the original item IDs.
struct PlanLocation {
    private var root = -1
    private var prefix: String?

    mutating func resolve(_ item: PlanItem, sources: [URL]) throws -> PlanItem {
        guard sources.indices.contains(item.root) else { throw CopyIssue("清单来源编号异常") }
        let selected = sources[item.root]
        if item.depth == 0 {
            guard item.root == root + 1,
                item.url.lastPathComponent.utf8.elementsEqual(selected.lastPathComponent.utf8)
            else { throw CopyIssue("清单与所选来源名称不符") }
            root = item.root
            prefix = item.url.path.utf8.elementsEqual(selected.path.utf8) ? nil : item.url.path + "/"
        }
        guard item.root == root else { throw CopyIssue("清单来源顺序异常") }
        guard let prefix else { return item }
        var url = selected
        if item.depth > 0 {
            let path = item.url.path.utf8
            guard path.starts(with: prefix.utf8) else { throw CopyIssue("清单项目超出原来源目录") }
            let relative = String(decoding: path.dropFirst(prefix.utf8.count), as: UTF8.self)
            let components = relative.split(separator: "/", omittingEmptySubsequences: false)
            guard components.count == item.depth,
                components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.utf8.contains(0) })
            else { throw CopyIssue("清单中的相对位置无效") }
            for component in components {
                url = url.appending(component: String(component), directoryHint: .notDirectory)
            }
        }
        return PlanItem(
            id: item.id, root: root, depth: item.depth, url: url,
            stamp: item.stamp, folder: item.folder, unsupported: item.unsupported)
    }
}
