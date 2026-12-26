import AppKit
import Observation

@MainActor @Observable
final class Workspace {
    private(set) var sessions: [Session] = []
    var current: Session
    private(set) var running: Session?
    private var queue: [Session] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var showWindow: (() -> Void)?
    @ObservationIgnored var hideWindow: (() -> Void)?
    let storage: URL
    private let preferences: UserDefaults
    private(set) var recent: [String]

    init(storage: URL = Transfer.storage, preferences: UserDefaults = .standard) {
        self.storage = storage
        self.preferences = preferences
        recent = preferences.stringArray(forKey: "recent") ?? []
        let pending = Transfer.pending(in: storage).map { Session($0) }
        current = pending.first ?? Session()
        sessions = pending.isEmpty ? [current] : pending
    }

    func prepare(_ urls: [URL] = []) {
        let canReuse = current.state == .draft && current.sources.isEmpty &&
            current.destination == nil && !current.checkingDestination
        if !canReuse {
            current = Session()
            sessions.append(current)
        }
        current.append(urls)
        showWindow?()
    }

    func start(_ session: Session) {
        guard session.state == .draft || session.state == .paused || session.state == .failed else { return }
        guard let job = session.pinned ?? session.freeze() else { return }
        do { try job.save(in: storage) }
        catch {
            session.notice = error.localizedDescription
            if session.state == .draft { session.pinned = nil }
            return
        }
        recent.removeAll { $0 == job.destination.path }
        recent.insert(job.destination.path, at: 0)
        recent = Array(recent.prefix(6))
        preferences.set(recent, forKey: "recent")
        session.state = .queued
        session.notice = nil
        queue.append(session)
        runNext()
    }

    private func runNext() {
        guard running == nil, !queue.isEmpty else { return }
        let session = queue.removeFirst()
        guard let job = session.pinned else { return }
        running = session
        session.progress = ProgressInfo()
        session.state = .running
        task = Task {
            do {
                let info = try await CopyWorker.run(job, storage: storage, ask: { name in
                    return await self.resolveConflict(in: session, name: name)
                }, report: { value in
                    Task { @MainActor in
                        if session.state == .running { session.progress = value }
                    }
                })
                session.progress = info
                session.state = info.failures == 0 ? .finished : .failed
                if session.closeOnSuccess, session.state == .finished, info.skipped == 0,
                   current === session, queue.isEmpty { hideWindow?() }
            } catch is CancellationError {
                session.state = .paused
                session.notice = "已保存进度，继续时将检查已写入的数据。"
            } catch {
                session.notice = error.localizedDescription
                session.state = .failed
            }
            session.resolve(.skip)
            running = nil
            task = nil
            runNext()
        }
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
            session.resolve(.skip)
        } else if session.state == .queued {
            queue.removeAll { $0 === session }
            session.state = .paused
        }
    }

    func dismiss(_ session: Session) {
        guard session.state == .draft || session.state == .finished else { return }
        session.invalidate()
        sessions.removeAll { $0 === session }
        if sessions.isEmpty { sessions.append(Session()) }
        if current === session, let other = sessions.last { current = other }
    }

    func clearRecent() {
        preferences.removeObject(forKey: "recent")
        recent = []
    }
}
