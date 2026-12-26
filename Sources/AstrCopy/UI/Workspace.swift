import AppKit
import Observation

@MainActor @Observable
final class Workspace {
    private(set) var sessions: [Session] = []
    private(set) var history: [FinishedTransfer]
    var current: Session
    private(set) var active: [Session] = []
    var running: Session? { active.first }
    private var workerLimit: Int
    var parallelism: Int {
        get { workerLimit }
        set {
            workerLimit = min(4, max(1, newValue))
            preferences.set(workerLimit, forKey: "parallelism")
            runNext()
        }
    }
    private(set) var cleaning: Session?
    var busy: Bool { !active.isEmpty || cleaning != nil || sessions.contains { $0.state == .discarding } }
    @ObservationIgnored var revealSidebar: (() -> Void)?
    @ObservationIgnored var openSettings: ((SettingsPage) -> Void)?
    @ObservationIgnored var playCompletion: (() -> Void)?
    var lastServiceUse: Date?
    var defaults: Preferences {
        didSet {
            if let encoded = try? JSONEncoder().encode(defaults) {
                preferences.set(encoded, forKey: Preferences.key)
            }
            if !defaults.rememberTargets && oldValue.rememberTargets { clearRecent() }
            updateBadge()
            // Only update fields still following the defaults on a pristine draft.
            if current.state == .draft, current.sources.isEmpty, current.destination == nil,
                current.pendingDrop == 0, !current.checkingDestination
            {
                if current.copyVerification == oldValue.copyVerification {
                    current.copyVerification = defaults.copyVerification
                }
                if current.moveVerification == oldValue.moveVerification {
                    current.moveVerification = defaults.moveVerification
                }
                if current.keepPermissions == oldValue.keepPermissions {
                    current.keepPermissions = defaults.keepPermissions
                }
                if current.keepXattrs == oldValue.keepXattrs { current.keepXattrs = defaults.keepXattrs }
                if current.collision == oldValue.collision { current.collision = defaults.collision }
                if current.limitMiB == oldValue.limitMiB { current.limitMiB = defaults.limitMiB }
                if current.keepDate == oldValue.keepDate { current.keepDate = defaults.keepDate }
                if current.stayAwake == oldValue.stayAwake { current.stayAwake = defaults.stayAwake }
                if current.closeOnSuccess == oldValue.closeOnSuccess {
                    current.closeOnSuccess = defaults.closeOnSuccess
                }
            }
        }
    }
    var pausedAll = false
    private var queue: [Session] = []
    private var quitting = false
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?
    @ObservationIgnored var showWindow: (() -> Void)?
    @ObservationIgnored var notifyConflict: (() -> Void)?
    @ObservationIgnored var hideWindow: (() -> Void)?
    @ObservationIgnored var badge: ((String?) -> Void)?
    let storage: URL
    private let preferences: UserDefaults
    private(set) var recent: [String]

    init(storage: URL = Transfer.storage, preferences: UserDefaults = .standard) {
        self.storage = storage
        self.preferences = preferences
        let initial = Preferences.load(preferences)
        defaults = initial
        lastServiceUse = preferences.object(forKey: "service.lastUsed") as? Date
        let count = preferences.integer(forKey: "parallelism")
        workerLimit = (1...4).contains(count) ? count : 2
        recent = initial.rememberTargets ? (preferences.stringArray(forKey: "recent") ?? []) : []
        history = FinishedTransfer.history(in: storage)
        let pending = Transfer.pending(in: storage).map { Session($0) }
        current = pending.first ?? initial.draft()
        sessions = pending.isEmpty ? [current] : pending
        for session in pending { session.restoreProgress(in: storage) }
    }

    func receiveService(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        lastServiceUse = .now
        preferences.set(lastServiceUse, forKey: "service.lastUsed")
        prepare(urls)
    }

    func prepare(_ urls: [URL] = []) {
        let canReuse =
            !urls.isEmpty && current.state == .draft && current.sources.isEmpty && current.destination == nil
            && !current.checkingDestination && current.pendingDrop == 0
        if !canReuse {
            current = defaults.draft()
            sessions.append(current)
        }
        current.append(urls)
        showWindow?()
    }

    /// Pin the selected locations before waiting behind another transfer.
    /// Saving the task here does not create files in the destination.
    func start(_ session: Session) {
        guard [.draft, .paused, .failed, .waiting].contains(session.state) else { return }
        session.waitingTask?.cancel()
        session.waitingTask = nil
        session.notice = nil
        if session.state != .draft, session.pinned?.locations != nil {
            session.state = .queued
            queue.append(session)
            runNext()
            return
        }
        guard let job = session.pinned ?? session.freeze() else { return }
        session.state = .preparing
        queue.append(session)
        session.pinTask = Task {
            defer {
                session.pinTask = nil
                runNext()
            }
            do {
                let pinned = try await job.pinned()
                try Task.checkCancellation()
                if let selected = session.chosenTarget, let live = pinned.locations?.target, !selected.matches(live)
                {
                    throw CopyIssue("选定的目标文件夹已被替换，请重新选择。")
                }
                try pinned.save(in: storage)
                session.pinned = pinned
                if defaults.rememberTargets {
                    recent.removeAll { $0 == pinned.destination.path }
                    recent.insert(pinned.destination.path, at: 0)
                    recent = Array(recent.prefix(6))
                    preferences.set(recent, forKey: "recent")
                }
                session.state = .queued
            } catch {
                queue.removeAll { $0 === session }
                session.pinned = nil
                session.state = .draft
                if !Task.isCancelled { session.notice = error.localizedDescription }
            }
        }
    }

    private func runNext() {
        guard !quitting, !pausedAll, cleaning == nil else { return }
        while active.count < parallelism, let index = queue.firstIndex(where: canLaunch) {
            let next = queue.remove(at: index)
            if let job = next.pinned { launch(next, job) }
        }
    }

    private func canLaunch(_ session: Session) -> Bool {
        guard session.state == .queued, let job = session.pinned else { return false }
        for prior in queue {
            if prior === session { break }
            if let earlier = prior.pinned, job.intersects(earlier) { return false }
        }
        return !active.contains { other in
            guard let current = other.pinned else { return true }
            return job.intersects(current)
        }
    }

    func pauseAll() {
        pausedAll = true
        for session in active + queue + sessions.filter({ $0.state == .waiting }) {
            pause(session)
        }
        pausedAll = false
    }

    func resumeAll() {
        for session in sessions where session.state == .paused { start(session) }
    }

    func prioritize(_ session: Session) {
        guard session.state == .queued, let index = queue.firstIndex(where: { $0 === session }) else { return }
        queue.insert(queue.remove(at: index), at: 0)
        runNext()
    }

    func position(_ session: Session) -> Int? {
        queue.firstIndex(where: { $0 === session }).map { $0 + 1 }
    }

    func repeatTask(_ original: Session) {
        let draft = defaults.draft()
        draft.move = original.move
        draft.copyVerification = original.copyVerification
        draft.moveVerification = original.moveVerification
        draft.keepPermissions = original.keepPermissions
        draft.keepXattrs = original.keepXattrs
        draft.keepDate = original.keepDate
        draft.collision = original.collision
        draft.mergeFolders = original.mergeFolders
        draft.keepPrevious = original.keepPrevious
        draft.limitMiB = original.limitMiB
        draft.closeOnSuccess = original.closeOnSuccess
        draft.stayAwake = original.stayAwake
        draft.append(original.sources)
        if let target = original.destination { draft.chooseTarget([target]) }
        draft.notice = "已按原设置新建草稿。请核对来源、目标和同名处理方式。"
        sessions.append(draft)
        current = draft
        showWindow?()
    }

    func duplicate(_ job: Transfer) {
        current = Session()
        sessions.append(current)
        current.append(job.sources)
        current.copyVerification = job.verificationMode
        current.keepPermissions = job.keepPermissions == true
        current.keepXattrs = job.keepXattrs != false
        current.limitMiB = job.limitMiB ?? 0
        current.keepDate = job.keepDate
        current.stayAwake = job.stayAwake
        current.mergeFolders = job.mergeFolders == true
        current.chooseTarget([job.destination])
        current.notice = "已新建复制草稿，请确认来源、目标和同名策略。"
    }

    private func updateBadge() {
        guard defaults.dockProgress else {
            badge?(nil)
            return
        }
        if active.count > 1 {
            badge?("\(active.count) 项")
        } else if let first = active.first {
            badge?(String(Int(first.progress.fraction * 100)) + "%")
        } else {
            badge?(sessions.contains(where: { $0.state == .failed }) ? "!" : nil)
        }
    }

    private func launch(_ session: Session, _ job: Transfer) {
        active.append(session)
        // A failed attempt to reach an offline volume must not erase the
        // previous checkpoint from the waiting or paused screen.
        session.progress.stage = "核对存储位置"
        session.progress.speed = 0
        session.progress.remaining = nil
        session.progress.path = ""
        session.progress.currentBytes = nil
        session.progress.currentSize = nil
        session.samples = []
        session.state = .running
        let runID = UUID()
        session.workerID = runID
        tasks[session.id] = Task {
            defer {
                session.cancelQuestion()
                active.removeAll { $0 === session }
                tasks.removeValue(forKey: session.id)
                if let cleanup = session.cancelAfterStop {
                    session.cancelAfterStop = nil
                    // A completed worker wins the race. Never discard a finished transfer.
                    if !quitting { discard(session, removingPartials: cleanup) }
                }
                updateBadge()
                runNext()
            }
            do {
                let info = try await CopyWorker.run(
                    job, storage: storage,
                    ask: { name in
                        await self.resolveConflict(in: session, name: name)
                    },
                    report: { value in
                        Task { @MainActor in
                            if session.state == .running, session.workerID == runID {
                                session.update(value)
                                self.updateBadge()
                            }
                        }
                    })
                session.progress = info
                session.state = info.failures == 0 ? .finished : .failed
                if session.state == .finished {
                    history = FinishedTransfer.history(in: storage)
                    pruneHistory()
                    if defaults.sound && info.skipped == 0 && !session.move { playCompletion?() }
                }
                if session.closeOnSuccess, !session.move, active.count == 1, session.state == .finished,
                    info.skipped == 0,
                    current === session, queue.isEmpty
                {
                    hideWindow?()
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    session.state = .paused
                    session.notice = "已保存进度，继续时将检查已写入的数据。"
                } else {
                    handle(error, in: session)
                }
            }
        }
    }

    private func handle(_ error: Error, in session: Session) {
        if let cloud = error as? CloudWait {
            session.state = .paused
            session.notice = cloud.localizedDescription
        } else if TransferFailure.space(error) {
            session.state = .paused
            session.notice = "空间或配额不足。请腾出空间后点「继续」，已写入的文件会保留。"
        } else if session.pinned?.locations?.usesExternalStorage == true,
            TransferFailure.connection(error) || TransferFailure.posix(error) == .ENOENT
        {
            session.failuresInARow += 1
            let delay = min(60, 2 << min(session.failuresInARow, 5))
            // A permanently removed file must not cause an endless retry loop.
            if session.failuresInARow > 8 {
                session.state = .paused
                session.notice = "多次重试后仍不可用。请检查原文件和设备。挂载路径变化时可用「重新定位」。"
                return
            }
            session.state = .waiting
            session.notice = "设备或共享暂时不可用，\(delay) 秒后自动重试。也可以在 Finder 中重新挂载。"
            session.waitingTask = Task { [weak self, weak session] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let session, session.state == .waiting else { return }
                self?.start(session)
            }
        } else {
            session.notice = error.localizedDescription
            session.state = .failed
        }
    }

    func beginShutdown() {
        quitting = true
        for session in sessions {
            session.waitingTask?.cancel()
            session.pinTask?.cancel()
        }
        cleanupTask?.cancel()
        for session in active { pause(session) }
    }

    func checkWaiting() {
        for session in sessions where session.state == .waiting { start(session) }
    }

    private func resolveConflict(in session: Session, name: Conflict) async -> Transfer.Collision {
        if (name.folder ? session.folderDecision : session.decision).map(name.allows) != true {
            if current.conflict == nil && !current.showDetails && !current.showReview
                && !current.showMoveConfirmation
            {
                current = session
            } else {
                revealSidebar?()
            }
            notifyConflict?()
        }
        return await session.ask(name)
    }

    func pause(_ session: Session) {
        if active.contains(where: { $0 === session }) {
            session.state = .pausing
            tasks[session.id]?.cancel()
            session.cancelQuestion()
        } else if session.state == .preparing {
            session.pinTask?.cancel()
        } else if session.state == .queued || session.state == .waiting {
            session.waitingTask?.cancel()
            session.waitingTask = nil
            queue.removeAll { $0 === session }
            session.state = .paused
            runNext()
        }
    }

    func requestCancellation(_ session: Session) {
        guard [.running, .paused, .queued, .waiting, .failed].contains(session.state) else { return }
        current = session
        showWindow?()
        session.showDiscard = true
    }

    func cancelTransfer(_ session: Session, removingPartials: Bool) {
        guard sessions.contains(where: { $0 === session }), session.pinned != nil else { return }
        if session.state == .running {
            session.cancelAfterStop = removingPartials
            pause(session)
            return
        }
        if session.state == .queued || session.state == .waiting { pause(session) }
        discard(session, removingPartials: removingPartials)
    }

    func discard(_ session: Session, removingPartials: Bool) {
        guard [.paused, .failed].contains(session.state), let job = session.pinned else { return }
        session.state = .discarding
        Task {
            do {
                try await Cleanup.discard(job, storage: storage, includingPartials: removingPartials, archive: true)
                history = FinishedTransfer.history(in: storage)
                session.state = .finished
                dismiss(session)
            } catch {
                session.notice = error.localizedDescription
                session.state = .failed
            }
        }
    }

    func dismiss(_ session: Session, closeIfEmpty: Bool = false) {
        guard session.state == .draft || session.state == .finished else { return }
        session.invalidate()
        sessions.removeAll { $0 === session }
        if sessions.isEmpty {
            sessions.append(defaults.draft())
            if closeIfEmpty { hideWindow?() }
        }
        if current === session, let other = sessions.last { current = other }
        pruneHistory()
    }

    func review(_ item: FinishedTransfer) {
        if let open = sessions.first(where: { $0.id == item.id }) {
            current = open
        } else {
            current = Session(finished: item)
            sessions.append(current)
        }
    }

    private func pruneHistory() {
        let active = Set(
            sessions.filter { $0.state != .finished || $0 === current || $0.showReview || $0.showDetails }.map(\.id)
        )
        let expired = history.dropFirst(20)
            .filter {
                !active.contains($0.id) && $0.result.moveState != .pending && $0.result.moveState != .interrupted
            }
        for old in expired {
            do {
                try old.job.forget(in: storage)
                history.removeAll { $0.id == old.id }
                sessions.removeAll { $0.id == old.id }
            } catch { current.notice = "未能移除过期历史记录。" }
        }
    }

    func clearHistory() {
        guard cleaning == nil else { return }
        for item in history {
            do {
                try item.job.forget(in: storage)
                history.removeAll { $0.id == item.id }
                if let open = sessions.first(where: { $0.id == item.id }) { dismiss(open) }
            } catch { current.notice = "无法清除历史记录 · " + error.localizedDescription }
        }
    }

    func finishMove(_ session: Session, remove: Bool) {
        guard !busy, session.state == .finished, session.progress.moveState == .pending, let job = session.pinned
        else { return }
        cleaning = session
        session.state = .cleaning
        session.notice = nil
        cleanupTask = Task {
            defer {
                history = FinishedTransfer.history(in: storage)
                if let saved = history.first(where: { $0.id == job.id }) { session.progress = saved.result }
                session.state = .finished
                cleaning = nil
                cleanupTask = nil
                runNext()
            }
            do {
                session.progress = try await MoveFinalizer.finish(job, storage: storage, remove: remove) { line in
                    Task { @MainActor in
                        if session.state == .cleaning { session.notice = line }
                    }
                }
                session.notice = nil
            } catch {
                session.notice = error is CancellationError ? "已停止。请核对两端文件。" : error.localizedDescription
            }
        }
    }

    func stopCleanup() { cleanupTask?.cancel() }

    func clearRecent() {
        preferences.removeObject(forKey: "recent")
        recent = []
    }
}
