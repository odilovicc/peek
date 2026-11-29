// Rules of the app lock, pure and unit-tested; plus the persisted list of protected apps.

import Foundation

struct AppLockPolicy {
    /// Re-ask after the app has not been in use this long.
    var relockAfter: TimeInterval = 5 * 60
    var maxFailures = 3
    var lockoutDuration: TimeInterval = 60

    struct AppState: Equatable {
        var unlockedAt: Date?
        var lastActive: Date?
        var failures = 0
        var lockedOutUntil: Date?
    }

    func needsAuth(_ state: AppState, now: Date) -> Bool {
        guard let reference = state.lastActive ?? state.unlockedAt, state.unlockedAt != nil else { return true }
        return now.timeIntervalSince(reference) > relockAfter
    }

    /// Call while the app is in front (and when it loses focus). `idle` is the time since the last
    /// keyboard/mouse input: real use keeps the grant alive, so a system dialog that steals focus
    /// for a moment (Touch ID, a password prompt) doesn't re-lock an app you were working in.
    /// A pause longer than `relockAfter` is not bridged: coming back later still asks again.
    func markInUse(_ state: inout AppState, idle: TimeInterval, now: Date) {
        guard state.unlockedAt != nil, let last = state.lastActive else { return }
        let usedAt = now.addingTimeInterval(-idle)
        guard usedAt > last, usedAt.timeIntervalSince(last) <= relockAfter else { return }
        state.lastActive = usedAt
    }

    func lockoutRemaining(_ state: AppState, now: Date) -> TimeInterval {
        max(state.lockedOutUntil?.timeIntervalSince(now) ?? 0, 0)
    }

    func attemptsLeft(_ state: AppState) -> Int { max(maxFailures - state.failures, 0) }

    /// Counts a stranger / spoof. Returns true when this failure starts a lockout.
    @discardableResult
    func recordFailure(_ state: inout AppState, now: Date) -> Bool {
        guard lockoutRemaining(state, now: now) == 0 else { return false }
        state.failures += 1
        guard state.failures >= maxFailures else { return false }
        state.failures = 0
        state.lockedOutUntil = now.addingTimeInterval(lockoutDuration)
        return true
    }

    func grant(_ state: inout AppState, now: Date) {
        state.unlockedAt = now
        state.lastActive = now
        state.failures = 0
        state.lockedOutUntil = nil
    }

    func revoke(_ state: inout AppState) {
        state.unlockedAt = nil
        state.lastActive = nil
    }
}

struct ProtectedApp: Codable, Equatable, Identifiable {
    let bundleID: String
    let name: String
    let path: String
    /// "Строгий режим": opaque cover over the windows AND the app's menus (default: blur only).
    var fullCover = false
    var id: String { bundleID }

    init(bundleID: String, name: String, path: String, fullCover: Bool = false) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.fullCover = fullCover
    }

    /// Entries saved before `fullCover` existed must keep loading.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        fullCover = try c.decodeIfPresent(Bool.self, forKey: .fullCover) ?? false
    }
}

/// UserDefaults-backed: it must be readable while the Peek session is closed (Touch ID still works then).
enum AppLockStore {
    private static let defaults = UserDefaults.standard

    /// Covering these would trap the user or break the system.
    static let forbidden: Set<String> = ["dev.peek.app", "com.apple.finder", "com.apple.loginwindow", "com.apple.dock"]

    static var apps: [ProtectedApp] {
        get { defaults.data(forKey: "Peek.protectedApps").flatMap { try? JSONDecoder().decode([ProtectedApp].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "Peek.protectedApps") }
    }

    static var relockMinutes: Int {
        get { defaults.object(forKey: "Peek.appRelockMinutes") as? Int ?? 5 }
        set { defaults.set(newValue, forKey: "Peek.appRelockMinutes") }
    }

    /// Lockouts survive a Peek restart.
    static var lockouts: [String: Date] {
        get { defaults.dictionary(forKey: "Peek.appLockouts") as? [String: Date] ?? [:] }
        set { defaults.set(newValue, forKey: "Peek.appLockouts") }
    }
}
