// Face unlock for two contexts:
//  • lock screen — waking the display auto-scans; a manual lock (⌃⌘Q) only arms the island
//    (otherwise Peek would reopen the Mac you just locked); hover/click scans.
//  • system password prompt — SecurityAgent / coreautha secure field focused → scan right away.
//
// A scan succeeds only when the face matches AND liveness (if enabled) has confirmed. Right before
// typing, the context is re-verified (screen really locked / that prompt's secure field still focused).

import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class UnlockCoordinator {
    enum Phase: Equatable {
        case hidden
        case armed
        case scanning(String)
        case success
        case failure(String)
        case notice(String)
    }

    enum Context: Equatable {
        case lockScreen
        case prompt(SystemPrompt)
    }

    private(set) var phase: Phase = .hidden
    private(set) var context: Context = .lockScreen
    /// Bumped on every failure so the view can replay its shake.
    private(set) var failureCount = 0

    /// Called when the screen locks (the app cancels onboarding then).
    var onLock: (() -> Void)?

    private let core: PeekCore
    private let island: IslandController
    private let monitor = LockMonitor()
    private let prompts = SystemPromptWatcher()
    private var scan: FaceScan?
    private var inputTrigger: InputTrigger?
    private var inputTask: Task<Void, Never>?

    init(core: PeekCore, island: IslandController) {
        self.core = core
        self.island = island
    }

    func start() {
        monitor.onEvent = { [weak self] event in self?.handle(event) }
        monitor.start()
        prompts.onAppear = { [weak self] prompt in self?.promptAppeared(prompt) }
        prompts.onDisappear = { [weak self] in self?.promptDisappeared() }
        prompts.start()
    }

    // MARK: Lock screen events

    private func handle(_ event: LockMonitor.Event) {
        EventLog.log("lock", "event: \(event)\(monitor.isSleeping ? " (sleeping)" : "")")
        switch event {
        case .locked:
            watchInput()
            onLock?()
            if case .prompt = context { reset() }
            settleThen { $0.evaluateLock(autoScan: false) }
        case .wake:
            settleThen { $0.evaluateLock(autoScan: true) }
        case .unlocked:
            inputTask?.cancel()
            didUnlock()
        }
    }

    /// While locked, new keyboard / trackpad activity starts a scan (see InputTrigger).
    private func watchInput() {
        inputTask?.cancel()
        inputTrigger = InputTrigger(lockedAt: Date())
        inputTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, PeekSettings.scansOnTouch else { continue }
                let fired = self.inputTrigger?.update(idle: InputTrigger.systemIdle, now: Date()) ?? false
                guard fired, LockMonitor.isScreenLocked(), !self.monitor.isSleeping else { continue }
                switch self.phase {
                case .scanning, .success: continue
                default:
                    EventLog.log("lock", "input at the lock screen → scan")
                    self.context = .lockScreen
                    self.beginScan()
                }
            }
        }
    }

    /// The session server's lock flag lags notifications right after wake.
    private func settleThen(_ action: @escaping (UnlockCoordinator) -> Void) {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if let self { action(self) }
        }
    }

    private func evaluateLock(autoScan: Bool) {
        guard LockMonitor.isScreenLocked(), !monitor.isSleeping else { return }
        context = .lockScreen
        if SystemAuthState.requiresManualPassword {
            EventLog.log("lock", "macOS requires a typed password — staying out of the way")
            stopScan()
            hide()
            return
        }
        if case .scanning = phase { return }
        if phase == .success { return }
        if let problem = readinessProblem {
            EventLog.log("lock", "not ready: \(problem)")
            show(.notice(problem))
            return
        }
        if autoScan ? PeekSettings.scansOnWake : PeekSettings.scansOnManualLock { beginScan() } else if phase == .hidden {
            EventLog.log("lock", "armed — hover/click the island to scan")
            show(.armed)
        }
    }

    private func didUnlock() {
        guard context == .lockScreen else { return }
        let wasSuccess = phase == .success
        stopScan()
        Task {
            if wasSuccess { try? await Task.sleep(for: .milliseconds(500)) }
            if context == .lockScreen { hide() }
        }
        // Expired session: the user just typed their password anyway — ask for Touch ID now so
        // the next lock can be face-unlocked.
        if core.vault.state != .missing, !core.vault.isUnlocked, !SystemAuthState.requiresManualPassword {
            Task { try? await core.vault.unlock(reason: "включить разблокировку лицом") }
        }
    }

    // MARK: System prompt events

    private func promptAppeared(_ prompt: SystemPrompt) {
        EventLog.log("prompt", "password field focused in \(prompt.processName) (pid \(prompt.pid))")
        guard !LockMonitor.isScreenLocked() else { return }
        if case .scanning = phase, case .prompt = context { return }
        context = .prompt(prompt)
        // A closed session isn't worth a notice here — the user can just type or use Touch ID.
        if let problem = readinessProblem {
            EventLog.log("prompt", "skipped: \(problem)")
            return
        }
        beginScan()
    }

    private func promptDisappeared() {
        EventLog.log("prompt", "password field no longer focused (prompt closed or focus moved)")
        guard case .prompt = context else { return }
        let wasSuccess = phase == .success
        stopScan()
        Task {
            if wasSuccess { try? await Task.sleep(for: .milliseconds(500)) }
            if case .prompt = context { hide() }
            context = .lockScreen
        }
    }

    // MARK: Readiness

    private var readinessProblem: String? {
        if SystemAuthState.requiresManualPassword { return "macOS требует пароль вручную" }
        if core.vault.state == .missing { return "Peek не настроен" }
        if !core.vault.isUnlocked { return "Сессия Peek закрыта — войди паролем" }
        if !core.isSetUp { return "Peek не настроен до конца" }
        if Permissions.camera != .granted { return "Нет доступа к камере" }
        if !Permissions.accessibility { return "Нет Универсального доступа" }
        return nil
    }

    /// Is it still safe to type the password? Checked before scanning and again right before typing.
    private nonisolated static func contextIsLive(_ context: Context) -> Bool {
        switch context {
        case .lockScreen: return LockMonitor.isScreenLocked()
        case .prompt(let prompt): return SystemPromptProbe.focusedPasswordPrompt() == prompt
        }
    }

    // MARK: Scan

    /// Hover / click on the island.
    func retry() {
        if case .failure = phase { EventLog.log("scan", "retry via hover/click") }
        if phase == .armed { EventLog.log("scan", "start via hover/click") }
        switch phase {
        case .armed, .failure: beginScan()
        default: break
        }
    }

    private func beginScan() {
        guard readinessProblem == nil else { return }
        if context == .lockScreen, !LockMonitor.isScreenLocked() { return }
        scan?.cancel()
        let scan = FaceScan(core: core, label: Self.name(of: context))
        scan.onHint = { [weak self] hint in self?.setHint(hint) }
        scan.onFinish = { [weak self] outcome in
            if outcome == .matched { self?.succeed() } else { self?.fail(outcome.message) }
        }
        self.scan = scan
        show(.scanning("Смотрю…"))
        scan.start()
    }

    private func setHint(_ hint: String) {
        if case .scanning = phase, phase != .scanning(hint) { phase = .scanning(hint) }
    }

    private func succeed() {
        stopScan()
        show(.success)
        guard let password = core.vault.contents?.password else { return fail("Пароль не сохранён") }
        let context = self.context
        Task {
            // Re-verify right before typing: never type the password anywhere unexpected.
            guard await Task.detached(operation: { Self.contextIsLive(context) }).value else {
                return EventLog.log("type", "SKIPPED typing: context no longer live (screen unlocked / prompt lost focus)")
            }
            EventLog.log("type", "typing password into \(Self.name(of: context))")
            do {
                try await Task.detached { try KeystrokeInjector.typeAndReturn(password) }.value
            } catch {
                EventLog.log("type", "typing failed: \(error.localizedDescription)")
                return fail(error.localizedDescription)
            }
            let typedAt = Date()
            for _ in 0..<20 {   // up to 4 s for the password to be accepted
                try? await Task.sleep(for: .milliseconds(200))
                if !(await Task.detached(operation: { Self.contextIsLive(context) }).value) {
                    return EventLog.log("type", String(format: "ACCEPTED — %@ gone %.1fs after typing", Self.name(of: context), Date().timeIntervalSince(typedAt)))
                }
            }
            EventLog.log("type", "NOT ACCEPTED within 4s — stored password probably wrong")
            fail("Пароль не подошёл — перенастрой Peek")
        }
    }

    private func fail(_ message: String) {
        stopScan()
        failureCount += 1
        PeekSettings.haptic(.generic)
        show(.failure(message))
    }

    private func stopScan() {
        if scan != nil { inputTrigger?.scanEnded(now: Date()) }
        scan?.cancel()
        scan = nil
    }

    private func reset() {
        stopScan()
        hide()
        context = .lockScreen
    }

    private nonisolated static func name(of context: Context) -> String {
        switch context {
        case .lockScreen: return "lock screen"
        case .prompt(let p): return "\(p.processName) prompt"
        }
    }

    // MARK: Island

    private func show(_ next: Phase) {
        let wasHidden = phase == .hidden
        phase = next
        let size = Self.size(for: next)
        if wasHidden {
            island.present(LockIslandView(coordinator: self), size: size, canvas: CGSize(width: 580, height: 240),
                           onLockScreen: context == .lockScreen, takesKeyFocus: false)
        } else {
            island.resize(to: size)
        }
    }

    private func hide() {
        guard phase != .hidden else { return }
        phase = .hidden
        island.dismiss()
    }

    static func size(for phase: Phase) -> CGSize {
        let top = NotchGeometry.preferred().contentTopPadding
        let body: CGSize = switch phase {
        case .hidden, .armed: CGSize(width: 310, height: 60)
        case .scanning, .success: CGSize(width: 310, height: 64)
        case .failure: CGSize(width: 350, height: 72)
        case .notice: CGSize(width: 400, height: 64)
        }
        return CGSize(width: body.width, height: body.height + top)
    }
}
