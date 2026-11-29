// App lock: protected apps' windows are blurred until the owner's face (or Touch ID) unlocks them.
//
// • Locked app comes to the front → blur over its windows, keyboard captured, face scan.
// • Switching away, or a grant expiring in the background → the app is hidden, so its content
//   is never left visible.
// • Screen lock revokes every grant.
// This guards against people using your unlocked Mac; it is not a security boundary against
// someone who can quit Peek through Activity Monitor or Terminal.

import AppKit
import LocalAuthentication
import Observation

@MainActor
@Observable
final class AppLockCoordinator {
    enum Phase: Equatable {
        /// Locked by hand: waits for a click, so the owner sitting there isn't recognised at once.
        case armed
        case scanning(String)
        case success
        case failed(String)
        case lockedOut(Date)
        case needsTouchID(String)
    }

    private(set) var phase: Phase = .scanning("Смотрю…")
    private(set) var current: ProtectedApp?
    private(set) var attemptsLeft = 3
    private(set) var failureCount = 0
    /// Reports a manual lock that had no window to cover, so the app can confirm it on screen.
    var onLockedInBackground: (() -> Void)?

    private let core: PeekCore
    private let monitor = LockMonitor()
    private var policy = AppLockPolicy()
    private var states: [String: AppLockPolicy.AppState] = [:]
    private var runningApp: NSRunningApplication?
    private var overlay: AppLockOverlay?
    private var scan: FaceScan?
    private var lockoutTask: Task<Void, Never>?
    private var sweepTask: Task<Void, Never>?
    private var tokens: [NSObjectProtocol] = []
    private var authenticating = false

    /// System UI that may come to the front without meaning "the user switched apps".
    private static let ignoredFrontmost: Set<String> = [
        "com.apple.coreautha", "com.apple.SecurityAgent", "com.apple.loginwindow",
        "com.apple.LocalAuthentication.UIAgent",
    ]

    init(core: PeekCore) {
        self.core = core
        for (id, until) in AppLockStore.lockouts where until > Date() {
            states[id, default: .init()].lockedOutUntil = until
        }
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        observe(center, NSWorkspace.didActivateApplicationNotification) { $0.activated($1) }
        observe(center, NSWorkspace.didDeactivateApplicationNotification) { $0.deactivated($1) }
        observe(center, NSWorkspace.didTerminateApplicationNotification) { $0.terminated($1) }
        monitor.onEvent = { [weak self] event in
            if event == .locked { self?.screenLocked() }
            if event == .unlocked { self?.checkFrontmost() }
        }
        monitor.start()
        sweepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if let front = NSWorkspace.shared.frontmostApplication { self?.markInUse(front) }
                self?.hideExpiredBackgroundApps()
            }
        }
        protectionChanged()
    }

    /// The protected list or the relock time changed: apply to what is running right now.
    func protectionChanged() {
        policy.relockAfter = TimeInterval(AppLockStore.relockMinutes * 60)
        if let current, !AppLockStore.apps.contains(current) { dismiss() }
        hideExpiredBackgroundApps()
        checkFrontmost()
    }

    // MARK: Manual lock

    /// Menu-bar lock button, ⌃⌥⌘L, or the buttons in Peek: every protected app locks now.
    func lockNow() {
        guard !AppLockStore.apps.isEmpty, !authenticating, !LockMonitor.isScreenLocked() else { return }
        for key in states.keys { policy.revoke(&states[key]!) }
        EventLog.log("applock", "manual lock")
        PeekSettings.haptic(.levelChange)
        if let front = NSWorkspace.shared.frontmostApplication, let entry = protected(front) {
            lock(front, entry, armed: true)
        } else {
            onLockedInBackground?()
        }
        hideExpiredBackgroundApps()
    }

    /// Locks only the app in front, if it is on the list. Returns its name when it isn't.
    @discardableResult
    func lockCurrent() -> String? {
        guard !AppLockStore.apps.isEmpty, !authenticating, !LockMonitor.isScreenLocked(),
              let front = NSWorkspace.shared.frontmostApplication else { return nil }
        guard let entry = protected(front) else { return front.localizedName ?? "Это приложение" }
        if states[entry.bundleID] != nil { policy.revoke(&states[entry.bundleID]!) }
        EventLog.log("applock", "manual lock \(entry.name)")
        PeekSettings.haptic(.levelChange)
        lock(front, entry, armed: true)
        return nil
    }

    // MARK: Workspace events

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ handler: @escaping (AppLockCoordinator, NSRunningApplication) -> Void) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { if let self { handler(self, app) } }
        })
    }

    private func protected(_ app: NSRunningApplication) -> ProtectedApp? {
        guard let id = app.bundleIdentifier else { return nil }
        return AppLockStore.apps.first { $0.bundleID == id }
    }

    private func checkFrontmost() {
        if let app = NSWorkspace.shared.frontmostApplication { activated(app) }
    }

    private func activated(_ app: NSRunningApplication) {
        guard !authenticating, !Self.ignoredFrontmost.contains(app.bundleIdentifier ?? ""),
              !LockMonitor.isScreenLocked() else { return }

        if let current, app.bundleIdentifier != current.bundleID {
            // Switched away from a locked app: hide it so nothing stays on screen.
            runningApp?.hide()
            dismiss()
        }
        guard let entry = protected(app) else { return }
        if policy.needsAuth(states[entry.bundleID] ?? .init(), now: Date()) {
            lock(app, entry)
        } else {
            states[entry.bundleID]?.lastActive = Date()
        }
    }

    private func deactivated(_ app: NSRunningApplication) {
        markInUse(app)
    }

    private func markInUse(_ app: NSRunningApplication) {
        guard let entry = protected(app), current != entry, states[entry.bundleID] != nil else { return }
        policy.markInUse(&states[entry.bundleID]!, idle: InputTrigger.systemIdle, now: Date())
    }

    private func terminated(_ app: NSRunningApplication) {
        guard let entry = protected(app) else { return }
        if states[entry.bundleID] != nil { policy.revoke(&states[entry.bundleID]!) }
        if current == entry { dismiss() }
    }

    private func screenLocked() {
        for key in states.keys { policy.revoke(&states[key]!) }
        if current != nil {
            runningApp?.hide()
            dismiss()
        }
        hideExpiredBackgroundApps()
    }

    private func hideExpiredBackgroundApps() {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let now = Date()
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != front && !app.isHidden {
            guard let entry = protected(app) else { continue }
            var state = states[entry.bundleID] ?? .init()
            if policy.needsAuth(state, now: now) {
                if state.unlockedAt != nil { policy.revoke(&state); states[entry.bundleID] = state }
                app.hide()
            }
        }
    }

    // MARK: Lock overlay

    private func lock(_ app: NSRunningApplication, _ entry: ProtectedApp, armed: Bool = false) {
        if current == entry { return }
        dismiss()
        current = entry
        runningApp = app
        EventLog.log("applock", "locked \(entry.name)")
        let overlay = AppLockOverlay(coordinator: self)
        overlay.show(pid: app.processIdentifier, fullCover: entry.fullCover)
        self.overlay = overlay

        let state = states[entry.bundleID] ?? .init()
        attemptsLeft = policy.attemptsLeft(state)
        if policy.lockoutRemaining(state, now: Date()) > 0 {
            startLockoutCountdown(state.lockedOutUntil!)
        } else if armed {
            phase = .armed
        } else {
            startScan()
        }
    }

    private func dismiss() {
        scan?.cancel()
        scan = nil
        lockoutTask?.cancel()
        overlay?.close()
        overlay = nil
        current = nil
        runningApp = nil
    }

    /// "Скрыть приложение" / Escape.
    func hideApp() {
        runningApp?.hide()
        dismiss()
    }

    private var faceProblem: String? {
        if core.vault.state == .missing { return "Peek не настроен — используй Touch ID" }
        if !core.vault.isUnlocked { return "Сессия Peek закрыта — открой по Touch ID" }
        if !core.isSetUp { return "Лицо не настроено — используй Touch ID" }
        if Permissions.camera != .granted { return "Нет доступа к камере — используй Touch ID" }
        return nil
    }

    func startScan() {
        guard let entry = current, policy.lockoutRemaining(states[entry.bundleID] ?? .init(), now: Date()) == 0 else { return }
        if let problem = faceProblem {
            phase = .needsTouchID(problem)
            return
        }
        scan?.cancel()
        let scan = FaceScan(core: core, label: "app \(entry.name)")
        scan.onHint = { [weak self] hint in
            if case .scanning = self?.phase { self?.phase = .scanning(hint) }
        }
        scan.onFinish = { [weak self] outcome in self?.finished(outcome) }
        self.scan = scan
        phase = .scanning("Смотрю…")
        scan.start()
    }

    private func finished(_ outcome: FaceScan.Outcome) {
        guard let entry = current else { return }
        if outcome == .matched { return grant("лицом") }

        failureCount += 1
        PeekSettings.haptic(.generic)
        guard outcome.isIntrusion else {
            phase = .failed(outcome.message)
            return
        }
        var state = states[entry.bundleID] ?? .init()
        let lockedOut = policy.recordFailure(&state, now: Date())
        states[entry.bundleID] = state
        attemptsLeft = policy.attemptsLeft(state)
        EventLog.log("applock", "failed \(entry.name): \(outcome.message)")
        if lockedOut, let until = state.lockedOutUntil {
            AppLockStore.lockouts[entry.bundleID] = until
            EventLog.log("applock", "lockout \(entry.name) \(Int(policy.lockoutDuration))s")
            attemptsLeft = 0
            startLockoutCountdown(until)
        } else {
            phase = .failed(outcome.message)
        }
    }

    private func startLockoutCountdown(_ until: Date) {
        scan?.cancel()
        phase = .lockedOut(until)
        lockoutTask?.cancel()
        lockoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(until.timeIntervalSinceNow, 0)))
            guard let self, !Task.isCancelled, let entry = self.current else { return }
            AppLockStore.lockouts[entry.bundleID] = nil
            self.states[entry.bundleID]?.lockedOutUntil = nil
            self.attemptsLeft = self.policy.maxFailures
            self.phase = .failed("Можно попробовать снова")
        }
    }

    /// Fallback. Biometrics only — never a password field Peek or anyone else could fill.
    /// With a closed Peek session this opens it too (same single touch).
    func useTouchID() {
        guard let entry = current, !authenticating else { return }
        if case .lockedOut = phase { return }
        scan?.cancel()
        authenticating = true
        let reason = "открыть \(entry.name)"
        Task {
            defer {
                authenticating = false
                overlay?.refocus()
            }
            do {
                if core.vault.state != .missing, !core.vault.isUnlocked {
                    try await core.vault.unlock(reason: reason)
                } else {
                    try await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
                }
                if current == entry { grant("Touch ID") }
            } catch {
                if current == entry { phase = .failed("Touch ID отменён") }
            }
        }
    }

    private func grant(_ method: String) {
        guard let entry = current else { return }
        var state = states[entry.bundleID] ?? .init()
        policy.grant(&state, now: Date())
        states[entry.bundleID] = state
        AppLockStore.lockouts[entry.bundleID] = nil
        EventLog.log("applock", "unlocked \(entry.name) (\(method))")
        scan = nil
        phase = .success
        let app = runningApp
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            guard current == entry else { return }
            dismiss()
            app?.activate()
        }
    }
}
