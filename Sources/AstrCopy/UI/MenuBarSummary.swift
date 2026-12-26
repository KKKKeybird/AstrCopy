import Foundation

@MainActor
struct MenuBarSummary {
    let sessions: [Session]
    let recent: [FinishedTransfer]
    let running: Int
    let queued: Int
    let attention: Int

    init(board: Workspace) {
        func priority(_ session: Session) -> Int {
            if session.conflict != nil { return 0 }
            switch session.state {
            case .failed: return 0
            case .running, .cleaning, .pausing: return 1
            case .waiting, .preparing, .discarding: return 2
            case .queued: return 3
            case .paused: return 4
            case .draft, .finished: return 5
            }
        }
        sessions = board.sessions.filter { priority($0) < 5 }
            .sorted { priority($0) < priority($1) }
        running = sessions.filter { priority($0) == 1 }.count
        queued = sessions.filter { $0.state == .queued }.count
        let history = board.history.filter { $0.id != board.cleaning?.id }
        let pending = history.filter { $0.result.moveState == .pending || $0.result.moveState == .interrupted }
        attention = sessions.filter { priority($0) == 0 }.count + pending.count
        recent = pending.isEmpty ? Array(history.prefix(sessions.isEmpty ? 3 : 1)) : Array(pending.prefix(3))
    }

    var caption: String {
        if attention > 0 { return "\(attention) 项待处理" }
        if running > 0 { return queued > 0 ? "\(running) 项进行中 · \(queued) 项排队" : "\(running) 项进行中" }
        if queued > 0 { return "\(queued) 项排队" }
        if sessions.isEmpty { return "当前空闲" }
        return "\(sessions.count) 项已暂停或等待中"
    }

    var icon: String {
        if attention > 0 { return "exclamationmark.circle.fill" }
        if running > 0 { return "doc.on.doc.fill" }
        return "doc.on.doc"
    }
}
