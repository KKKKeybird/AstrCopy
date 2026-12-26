import Foundation

struct Preferences: Codable, Equatable {
    static let key = "transferPreferences.v1"
    static let limits = [0, 10, 25, 50, 100, 200, 500]
    var copyVerification = Verification.standard
    var moveVerification = Verification.strict
    var keepPermissions = false
    var keepXattrs = true
    var collision = Transfer.Collision.ask
    var limitMiB = 0
    var keepDate = true
    var stayAwake = true
    var closeOnSuccess = false
    var keepDock = false
    var sound = false
    var dockProgress = true
    var rememberTargets = true

    static func load(_ store: UserDefaults) -> Self {
        guard let data = store.data(forKey: key),
            var prefs = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        if !limits.contains(prefs.limitMiB) { prefs.limitMiB = 0 }
        if ![.ask, .skip, .keep].contains(prefs.collision) { prefs.collision = .ask }
        return prefs
    }

    @MainActor func draft() -> Session {
        let session = Session()
        session.collision = collision
        session.copyVerification = copyVerification
        session.moveVerification = moveVerification
        session.keepPermissions = keepPermissions
        session.keepXattrs = keepXattrs
        session.limitMiB = limitMiB
        session.keepDate = keepDate
        session.stayAwake = stayAwake
        session.closeOnSuccess = closeOnSuccess
        return session
    }
}
