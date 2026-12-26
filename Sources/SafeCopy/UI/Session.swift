import AppKit
import Observation

@MainActor @Observable
final class Session: Identifiable {
    enum State: String {
        case draft = "准备"
        case preparing = "正在检查"
        case discarding = "正在清理"
        case queued = "排队中"
        case running = "传输中"
        case pausing = "正在暂停"
        case paused = "已暂停"
        case waiting = "等待设备"
        case failed = "需要处理"
        case finished = "完成"
    }

    let id: UUID
    var state: State = .draft
    var sources: [URL] = []
    var destination: URL?
    var space: Int64?
    var sizes: [URL: Int64] = [:]
    var sourceBytes: Int64?
    var fileCount = 0
    var checkingDestination = false
    var checkingSources = false
    var collision = Transfer.Collision.ask
    var strict = false
    var requiresDirect = false
    var allowDirect = false
    var keepDate = true
    var stayAwake = true
    var closeOnSuccess = false
    var progress = ProgressInfo()
    var notice: String?
    var conflictName: String?
    var applyToRest = false
    var decision: Transfer.Collision?
    var expanded = false
    var pinned: Transfer?
    var showDiscard = false
    var showDetails = false
    var filter: ResultRow.Status?
    var failuresInARow = 0
    var pendingDrop = 0
    @ObservationIgnored var workerID = UUID()
    @ObservationIgnored var waitingTask: Task<Void, Never>?
    @ObservationIgnored var pinTask: Task<Void, Never>?
    @ObservationIgnored private var probe: Task<Void, Never>?
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var answer: CheckedContinuation<Transfer.Collision, Never>?

    init(_ job: Transfer? = nil) {
        id = job?.id ?? UUID()
        if let job {
            pinned = job
            sources = job.sources
            destination = job.destination
            collision = job.collision
            strict = job.strict
            requiresDirect = job.direct == true
            allowDirect = requiresDirect
            keepDate = job.keepDate
            stayAwake = job.stayAwake
            closeOnSuccess = job.closeOnSuccess
            state = .paused
            notice = "发现未完成的任务，继续前将核对来源和目标。"
        }
    }

    convenience init(finished: FinishedTransfer) {
        self.init(finished.job)
        state = .finished
        notice = nil
        progress = finished.result
    }

    var title: String {
        guard let first = sources.first else { return "新建任务" }
        return first.lastPathComponent + (sources.count > 1 ? " 等 \(sources.count) 项" : "")
    }

    var sourceDescription: String {
        guard let first = sources.first else { return "添加文件或文件夹" }
        let parent = first.deletingLastPathComponent()
        if sources.allSatisfy({ $0.deletingLastPathComponent() == parent }) { return parent.path }
        return "来自多个文件夹"
    }

    var canStart: Bool {
        state == .draft && !sources.isEmpty && destination != nil && !checkingDestination && pendingDrop == 0 && (!requiresDirect || allowDirect)
    }

    func freeze() -> Transfer? {
        guard canStart, let destination else { return nil }
        scan?.cancel()
        checkingSources = false
        notice = nil
        let job = Transfer(id: id, sources: sources, destination: destination, collision: collision,
                           strict: strict, direct: requiresDirect && allowDirect, keepDate: keepDate, stayAwake: stayAwake, closeOnSuccess: closeOnSuccess)
        pinned = job
        return job
    }

    func append(_ urls: [URL]) {
        guard state == .draft else { return }
        var seen = Set(sources.map { Data($0.path.utf8) })
        let next = urls.filter { $0.isFileURL && seen.insert(Data($0.path.utf8)).inserted }
        guard !next.isEmpty else { return }
        sources.append(contentsOf: next)
        refreshSizes()
    }

    func remove(_ items: Set<URL>) {
        guard state == .draft else { return }
        sources.removeAll { items.contains($0) }
        refreshSizes()
    }

    func removeAll() {
        guard state == .draft else { return }
        sources.removeAll()
        refreshSizes()
    }

    private func refreshSizes() {
        scan?.cancel()
        sourceBytes = nil
        fileCount = 0
        sizes.removeAll()
        checkingSources = !sources.isEmpty
        guard checkingSources else { return }
        let current = sources
        scan = Task { [weak self] in
            let result = await Preview.read(current)
            guard let self, !Task.isCancelled else { return }
            sizes = result.sizes
            sourceBytes = result.total
            fileCount = result.count
            checkingSources = false
        }
    }

    func chooseTarget(_ urls: [URL]) {
        guard state == .draft else { return }
        probe?.cancel()
        checkingDestination = false
        guard urls.count == 1, let url = urls.first, url.isFileURL else {
            notice = "请只拖入一个目标文件夹，原选择已保留。"
            return
        }
        checkingDestination = true
        notice = nil
        probe = Task { [weak self] in
            do {
                let result = try await Preview.destination(url)
                guard let self, !Task.isCancelled, state == .draft else { return }
                destination = result.0
                space = result.1
                requiresDirect = !result.2
                allowDirect = false
                checkingDestination = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                checkingDestination = false
                notice = error.localizedDescription
            }
        }
    }

    func openPicker(destination: Bool) {
        guard state == .draft else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = !destination
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = !destination
        panel.canCreateDirectories = destination
        panel.prompt = destination ? "选择目标" : "添加"
        panel.resolvesAliases = false
        panel.begin { [weak self] result in
            guard result == .OK else { return }
            if destination { self?.chooseTarget(panel.urls) }
            else { self?.append(panel.urls) }
        }
    }

    func ask(_ name: String) async -> Transfer.Collision {
        if let decision { return decision }
        if Task.isCancelled { return .skip }
        applyToRest = false
        conflictName = name
        return await withCheckedContinuation { answer = $0 }
    }

    func resolve(_ choice: Transfer.Collision) {
        if applyToRest { decision = choice }
        let pending = answer
        answer = nil
        conflictName = nil
        pending?.resume(returning: choice)
    }

    func invalidate() {
        probe?.cancel()
        scan?.cancel()
        waitingTask?.cancel()
        pinTask?.cancel()
        resolve(.skip)
    }
}
