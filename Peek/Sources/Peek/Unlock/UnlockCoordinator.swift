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
    private var streamID: UUID?
    private var timeoutTask: Task<Void, Never>?
    private var decider = UnlockDecider()
    private var liveness = LivenessAnalyzer()
    private var livenessConfirmed = false
    private var waitingForLiveness = false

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
        switch event {
        case .locked:
            onLock?()
            if case .prompt = context { reset() }
            settleThen { $0.evaluateLock(autoScan: false) }
        case .wake:
            settleThen { $0.evaluateLock(autoScan: true) }
        case .unlocked:
            didUnlock()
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
        if case .scanning = phase { return }
        if phase == .success { return }
        if let problem = readinessProblem {
            show(.notice(problem))
            return
        }
        if autoScan { beginScan() } else if phase == .hidden { show(.armed) }
    }

    private func didUnlock() {
        guard context == .lockScreen else { return }
        let wasSuccess = phase == .success
        stopStream()
        Task {
            if wasSuccess { try? await Task.sleep(for: .milliseconds(500)) }
            if context == .lockScreen { hide() }
        }
        // Expired session: the user just typed their password anyway — ask for Touch ID now so
        // the next lock can be face-unlocked.
        if core.vault.state != .missing, !core.vault.isUnlocked {
            Task { try? await core.vault.unlock(reason: "включить разблокировку лицом") }
        }
    }

    // MARK: System prompt events

    private func promptAppeared(_ prompt: SystemPrompt) {
        guard !LockMonitor.isScreenLocked() else { return }
        if case .scanning = phase, case .prompt = context { return }
        context = .prompt(prompt)
        // A closed session isn't worth a notice here — the user can just type or use Touch ID.
        guard readinessProblem == nil else { return }
        beginScan()
    }

    private func promptDisappeared() {
        guard case .prompt = context else { return }
        let wasSuccess = phase == .success
        stopStream()
        Task {
            if wasSuccess { try? await Task.sleep(for: .milliseconds(500)) }
            if case .prompt = context { hide() }
            context = .lockScreen
        }
    }

    // MARK: Readiness

    private var readinessProblem: String? {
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
        switch phase {
        case .armed, .failure: beginScan()
        default: break
        }
    }

    private func beginScan() {
        guard readinessProblem == nil else { return }
        if context == .lockScreen, !LockMonitor.isScreenLocked() { return }
        decider = UnlockDecider()
        liveness = LivenessAnalyzer()
        let mode = PeekSettings.liveness.mode
        liveness.modeProvider = { mode ?? .light }
        livenessConfirmed = mode == nil
        waitingForLiveness = false
        show(.scanning("Смотрю…"))
        if streamID == nil {
            streamID = core.faces.subscribe(withLiveness: mode != nil) { [weak self] analysis in self?.consume(analysis) }
        }
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            // Backstop: no frames at all, or a match that never got liveness confirmation.
            try? await Task.sleep(for: .seconds(UnlockDecider.Config().timeout + 1))
            guard let self, !Task.isCancelled, case .scanning = self.phase else { return }
            self.fail(self.waitingForLiveness ? "Не похоже на живое лицо" : "Лицо не найдено")
        }
    }

    private func consume(_ analysis: FrameAnalysis) {
        guard case .scanning = phase else { return }

        // Liveness is fed every frame with a face, matched or not — an independent gate.
        if !livenessConfirmed, let frame = analysis.liveness {
            switch liveness.observe(frame).decision {
            case .denied:
                return fail("Похоже на фото или экран")
            case .confirmed:
                livenessConfirmed = true
            case .pending:
                break
            }
        }

        let match = analysis.embedding.flatMap { embedding in
            core.modelIdentifier.flatMap { model in
                FaceMatcher.bestMatch(for: embedding, in: core.vault.contents?.identities ?? [], modelIdentifier: model)
            }
        }
        switch decider.feed(match: match) {
        case .matched where livenessConfirmed:
            succeed()
        case .matched:
            waitingForLiveness = true
            setHint("Моргни")
        case .notRecognized:
            fail("Не узнал")
        case .timedOut:
            fail("Лицо не найдено")
        case .pending:
            switch analysis.issue {
            case .tooFar?: setHint("Подвинься ближе")
            case .visionError?, .embedError?: setHint(analysis.issue!.message)
            default: setHint(waitingForLiveness ? "Моргни" : "Смотрю…")
            }
        }
    }

    private func setHint(_ hint: String) {
        if phase != .scanning(hint) { phase = .scanning(hint) }
    }

    private func succeed() {
        stopStream()
        show(.success)
        guard let password = core.vault.contents?.password else { return fail("Пароль не сохранён") }
        let context = self.context
        Task {
            // Re-verify right before typing: never type the password anywhere unexpected.
            guard await Task.detached(operation: { Self.contextIsLive(context) }).value else { return }
            do {
                try await Task.detached { try KeystrokeInjector.typeAndReturn(password) }.value
            } catch {
                return fail(error.localizedDescription)
            }
            for _ in 0..<20 {   // up to 4 s for the password to be accepted
                try? await Task.sleep(for: .milliseconds(200))
                if !(await Task.detached(operation: { Self.contextIsLive(context) }).value) { return }
            }
            fail("Пароль не подошёл — перенастрой Peek")
        }
    }

    private func fail(_ message: String) {
        stopStream()
        failureCount += 1
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        show(.failure(message))
    }

    private func stopStream() {
        timeoutTask?.cancel()
        core.faces.unsubscribe(streamID)
        streamID = nil
    }

    private func reset() {
        stopStream()
        hide()
        context = .lockScreen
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
