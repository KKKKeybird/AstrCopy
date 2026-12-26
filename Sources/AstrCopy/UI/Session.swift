import AppKit
import Observation

@MainActor @Observable
final class Session: Identifiable {
    enum State: String {
        case draft = "准备"
        case preparing = "正在检查"
        case cleaning = "完成移动中"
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
    var chosenTarget: Endpoint?
    var sizes: [URL: Int64] = [:]
    var sourceBytes: Int64?
    var fileCount = 0
    var cloudFiles = 0
    var cloudDirectories = 0
    var targetCloud: CloudLocation? { pinned?.locations?.target.cloud ?? chosenTarget?.cloud }
    var cloudSource: Bool { pinned?.locations?.sources.contains { $0.cloud != nil } == true }
    var checkingDestination = false
    var checkingSources = false
    var collision = Transfer.Collision.ask
    var move = false
    var mergeFolders = false
    var keepPrevious = true
    var showMoveConfirmation = false
    var copyVerification: Verification = .standard
    var moveVerification: Verification = .strict
    var verification: Verification {
        get { move ? moveVerification : copyVerification }
        set { if move { moveVerification = newValue } else { copyVerification = newValue } }
    }
    var keepPermissions = false
    var keepXattrs = true
    var requiresDirect = false
    var allowDirect = false
    var limitMiB = 0
    var keepDate = true
    var stayAwake = true
    var closeOnSuccess = false
    var progress = ProgressInfo()
    var samples: [SpeedSample] = []
    var notice: String?
    var conflict: Conflict?
    var conflictName: String? { conflict?.name }
    var folderDecision: Transfer.Collision?
    var applyToRest = false
    var decision: Transfer.Collision?
    var expanded = false
    var pinned: Transfer?
    var showDiscard = false
    var cancelAfterStop: Bool?
    var showDetails = false
    var showReview = false
    var filter: ResultRow.Status?
    var failuresInARow = 0
    var pendingDrop = 0
    @ObservationIgnored var lastTargetDrop = UUID()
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
            sourceDescription = describeSources()
            destination = job.destination
            collision = job.collision
            move = job.move == true
            mergeFolders = job.mergeFolders == true
            keepPrevious = job.keepPrevious != false
            verification = job.verificationMode
            keepPermissions = job.keepPermissions == true
            keepXattrs = job.keepXattrs != false
            requiresDirect = job.direct == true
            allowDirect = requiresDirect
            limitMiB = job.limitMiB ?? 0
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

    func update(_ value: ProgressInfo) {
        progress = value
        guard value.speed > 0, value.elapsed - (samples.last?.time ?? 0) >= 0.20 else { return }
        samples.removeAll { $0.time < value.elapsed - 30 }
        samples.append(SpeedSample(time: value.elapsed, speed: value.speed))
    }

    func restoreProgress(in storage: URL) {
        guard let pinned else { return }
        Task {
            let old = await Results.snapshot(pinned, storage: storage)
            if let old, state == .paused, progress.count == 0 { progress = old }
        }
    }

    func reselect(sourceParent: URL? = nil, in storage: URL) {
        guard let pinned, state == .paused || state == .failed else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "核对位置"
        panel.resolvesAliases = false
        if let parent = sourceParent {
            panel.message = "请选择重新挂载后包含原来源项目的文件夹。\n原位置为 " + parent.path
        } else {
            panel.message = "请重新选择同一个目标文件夹。\n原位置为 " + pinned.destination.path
        }
        panel.begin { response in
            guard response == .OK, let url = panel.url, self.state == .paused || self.state == .failed else {
                return
            }
            self.state = .preparing
            self.notice = nil
            self.pinTask = Task {
                defer {
                    self.pinTask = nil
                    self.state = .paused
                }
                do {
                    let next: Transfer
                    if let sourceParent {
                        next = try await pinned.confirmedSources(from: sourceParent, in: url)
                    } else {
                        next = try await pinned.confirmedTarget(url)
                    }
                    try Task.checkCancellation()
                    try await next.saveRelocation(in: storage)
                    self.pinned = next
                    self.destination = next.destination
                    self.sources = next.sources
                    self.sourceDescription = self.describeSources()
                    self.notice = "已核对原位置。点击「继续」后会重新检查两端。"
                } catch is CancellationError {
                    self.notice = "检查已取消，原位置不变。"
                } catch {
                    self.notice = error.localizedDescription
                }
            }
        }
    }

    var stateTitle: String {
        if state == .finished { return progress.historyTitle }
        if conflictName != nil { return "等待处理同名" }
        return state == .running ? progress.stage : state.rawValue
    }

    var title: String {
        guard let first = sources.first else { return "新建任务" }
        return first.lastPathComponent + (sources.count > 1 ? " 等 \(sources.count) 项" : "")
    }

    private(set) var sourceDescription = "添加文件或文件夹"

    private func describeSources() -> String {
        guard let first = sources.first else { return "添加文件或文件夹" }
        let parent = first.deletingLastPathComponent()
        if sources.allSatisfy({ $0.deletingLastPathComponent() == parent }) { return parent.path }
        return "来自多个文件夹"
    }

    var canStart: Bool {
        state == .draft && !sources.isEmpty && destination != nil && !checkingDestination && pendingDrop == 0
            && (!requiresDirect || allowDirect)
    }

    func freeze() -> Transfer? {
        guard canStart, let destination else { return nil }
        scan?.cancel()
        checkingSources = false
        notice = nil
        let job = Transfer(
            id: id, sources: sources, destination: destination, collision: collision,
            move: move, mergeFolders: mergeFolders, keepPrevious: keepPrevious, strict: verification == .strict,
            verification: verification, keepPermissions: keepPermissions, keepXattrs: keepXattrs,
            direct: requiresDirect && allowDirect, limitMiB: limitMiB, keepDate: keepDate,
            stayAwake: stayAwake, closeOnSuccess: closeOnSuccess && !move)
        pinned = job
        return job
    }

    func append(_ urls: [URL]) {
        guard state == .draft else { return }
        var seen = Set(sources.map { Data($0.path.utf8) })
        let next = urls.filter { $0.isFileURL && seen.insert(Data($0.path.utf8)).inserted }
        guard !next.isEmpty else { return }
        notice = nil
        sources.append(contentsOf: next)
        refreshSizes()
    }

    func remove(_ items: Set<URL>) {
        guard state == .draft else { return }
        sources.removeAll { items.contains($0) }
        refreshSizes()
    }

    private func refreshSizes() {
        scan?.cancel()
        sourceDescription = describeSources()
        sourceBytes = nil
        fileCount = 0
        cloudFiles = 0
        cloudDirectories = 0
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
            cloudFiles = result.placeholders
            cloudDirectories = result.deferredDirectories
            checkingSources = false
        }
    }

    func chooseTarget(_ urls: [URL]) {
        guard state == .draft else { return }
        lastTargetDrop = UUID()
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
                chosenTarget = result.3
                requiresDirect = !result.2
                if requiresDirect && collision.replaces { collision = .ask }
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
            if destination { self?.chooseTarget(panel.urls) } else { self?.append(panel.urls) }
        }
    }

    func ask(_ question: Conflict) async -> Transfer.Collision {
        if let action = question.folder ? folderDecision : decision, question.allows(action) { return action }
        if Task.isCancelled { return .skip }
        applyToRest = false
        conflict = question
        return await withCheckedContinuation { answer = $0 }
    }

    func resolve(_ choice: Transfer.Collision) {
        guard let pending = answer else { return }
        if applyToRest {
            if conflict?.folder == true { folderDecision = choice } else { decision = choice }
        }
        applyToRest = false
        answer = nil
        conflict = nil
        pending.resume(returning: choice)
    }

    func cancelQuestion() {
        applyToRest = false
        resolve(.skip)
    }

    func invalidate() {
        probe?.cancel()
        scan?.cancel()
        waitingTask?.cancel()
        pinTask?.cancel()
        cancelQuestion()
    }
}
