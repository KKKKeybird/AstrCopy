import AppKit
import Observation

@MainActor @Observable
final class Workspace {
    private(set) var sessions: [Session] = []
    private(set) var history: [FinishedTransfer]
    var current: Session
    private(set) var running: Session?
    private var queue: [Session] = []
    private var quitting = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var showWindow: (() -> Void)?
    @ObservationIgnored var hideWindow: (() -> Void)?
    @ObservationIgnored var badge: ((String?) -> Void)?
    let storage: URL
    private let preferences: UserDefaults
    private(set) var recent: [String]

    init(storage: URL = Transfer.storage, preferences: UserDefaults = .standard) {
        self.storage = storage
        self.preferences = preferences
        recent = preferences.stringArray(forKey: "recent") ?? []
        history = FinishedTransfer.history(in: storage)
        let pending = Transfer.pending(in: storage).map { Session($0) }
        current = pending.first ?? Session()
        sessions = pending.isEmpty ? [current] : pending
        for session in pending { session.restoreProgress(in: storage) }
    }

    func prepare(_ urls: [URL] = []) {
        let canReuse =
            current.state == .draft && current.sources.isEmpty && current.destination == nil
            && !current.checkingDestination && current.pendingDrop == 0
        if !canReuse {
            current = Session()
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
                recent.removeAll { $0 == pinned.destination.path }
                recent.insert(pinned.destination.path, at: 0)
                recent = Array(recent.prefix(6))
                preferences.set(recent, forKey: "recent")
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
        guard !quitting, running == nil, let session = queue.first, session.state == .queued,
            let job = session.pinned
        else { return }
        queue.removeFirst()
        running = session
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
        task = Task {
            defer {
                session.cancelQuestion()
                badge?(session.state == .failed ? "!" : nil)
                running = nil
                task = nil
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
                                self.badge?(String(Int(value.fraction * 100)) + "%")
                            }
                        }
                    })
                session.progress = info
                session.state = info.failures == 0 ? .finished : .failed
                if session.state == .finished {
                    history = FinishedTransfer.history(in: storage)
                    pruneHistory()
                }
                if session.closeOnSuccess, session.state == .finished, info.skipped == 0,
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
        if TransferFailure.space(error) {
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
        if let running { pause(running) }
    }

    func checkWaiting() {
        for session in sessions where session.state == .waiting { start(session) }
    }

    private func resolveConflict(in session: Session, name: String) async -> Transfer.Collision {
        if session.decision == nil {
            current = session
            showWindow?()
        }
        return await session.ask(name)
    }

    func pause(_ session: Session) {
        if session === running {
            session.state = .pausing
            task?.cancel()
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

    func discard(_ session: Session, removingPartials: Bool) {
        guard [.paused, .failed].contains(session.state), let job = session.pinned else { return }
        session.state = .discarding
        Task {
            do {
                try await Cleanup.discard(job, storage: storage, includingPartials: removingPartials)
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
            sessions.append(Session())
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
        let active = Set(sessions.map(\.id))
        let expired = history.dropFirst(20).filter { !active.contains($0.id) }
        for old in expired {
            do {
                try old.job.forget(in: storage)
                history.removeAll { $0.id == old.id }
            } catch { current.notice = "未能移除过期历史记录。" }
        }
    }

    func clearHistory() {
        for item in history {
            do {
                try item.job.forget(in: storage)
                history.removeAll { $0.id == item.id }
                if let open = sessions.first(where: { $0.id == item.id }) { dismiss(open) }
            } catch { current.notice = "无法清除历史记录 · " + error.localizedDescription }
        }
    }

    func clearRecent() {
        preferences.removeObject(forKey: "recent")
        recent = []
    }
}
