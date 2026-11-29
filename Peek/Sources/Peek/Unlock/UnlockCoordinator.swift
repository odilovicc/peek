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
    /// Logging only: best similarity seen this scan, liveness verdict, scan start.
    private var bestSimilarity: Float?
    private var loggedLiveness = false
    private var loggedWaiting = false
    private var scanStartedAt = Date()
    private var bestDepth: LivenessScoring.PoseDepthDetail?
    private var maxDeviceOverlap: CGFloat = 0
    private var maxGlare: Float = 0

    /// Liveness cues in use (tuned on 2026-11-29 journal data):
    /// • blink excluded — a phone photo passed via a false blink (landmark jitter);
    /// • glare excluded — fired on the owner's glasses (0.07–0.12) but not on photos (≤ 0.05);
    /// • device bezel kept — 0.89–1.00 on photos, ≤ 0.24 single frames on the owner;
    /// • depth-pose is the proof of life — a flat picture keeps the nose fixed relative to the eyes.
    static let heavyCues: Set<LivenessCue> = [.deviceDetected, .depthPose]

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
        if SystemAuthState.requiresManualPassword {
            EventLog.log("lock", "macOS requires a typed password — staying out of the way")
            stopStream()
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
        stopStream()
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
        stopStream()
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
        decider = UnlockDecider(config: .init(timeout: PeekSettings.scanTimeout))
        liveness = LivenessAnalyzer(windowDuration: 3)
        let mode = PeekSettings.liveness.mode
        liveness.modeProvider = { mode ?? .light }
        liveness.enabledCuesProvider = { Self.heavyCues }
        bestDepth = nil
        maxDeviceOverlap = 0
        maxGlare = 0
        livenessConfirmed = mode == nil
        waitingForLiveness = false
        bestSimilarity = nil
        loggedLiveness = false
        loggedWaiting = false
        scanStartedAt = Date()
        EventLog.log("scan", "start · context: \(contextName) · liveness: \(PeekSettings.liveness.rawValue)")
        show(.scanning("Смотрю…"))
        if streamID == nil {
            streamID = core.faces.subscribe(withLiveness: mode != nil) { [weak self] analysis in self?.consume(analysis) }
        }
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            // Backstop: no frames at all, or a match that never got liveness confirmation.
            try? await Task.sleep(for: .seconds(PeekSettings.scanTimeout + 4))
            guard let self, !Task.isCancelled, case .scanning = self.phase else { return }
            self.fail(self.waitingForLiveness ? "Поверни голову чуть сильнее" : "Лицо не найдено")
        }
    }

    private func consume(_ analysis: FrameAnalysis) {
        guard case .scanning = phase else { return }

        // Liveness is fed every frame with a face, matched or not — an independent gate.
        if !livenessConfirmed, let frame = analysis.liveness {
            let decision = liveness.observe(frame).decision
            recordLivenessStats(frame)
            switch decision {
            case .denied(let cue):
                EventLog.log("liveness", "DENIED by \(cue.title)")
                return fail("Похоже на фото или экран")
            case .confirmed(let cue):
                livenessConfirmed = true
                EventLog.log("liveness", "confirmed by \(cue?.title ?? "light mode (no deny cue fired)") after \(elapsed)")
            case .pending:
                break
            }
        }

        let match = analysis.embedding.flatMap { embedding in
            core.modelIdentifier.flatMap { model in
                FaceMatcher.bestMatch(for: embedding, in: core.vault.contents?.identities ?? [], modelIdentifier: model,
                                      threshold: PeekSettings.matchThreshold)
            }
        }
        if let m = match { bestSimilarity = max(bestSimilarity ?? -1, m.centroidSimilarity) }
        switch decider.feed(match: match) {
        case .matched(let m) where livenessConfirmed:
            EventLog.log("match", String(format: "MATCH %@ · centroid %.3f · best sample %.3f · %@", m.name, m.centroidSimilarity, m.maxSampleSimilarity, elapsed))
            succeed()
        case .matched:
            if !loggedWaiting {
                loggedWaiting = true
                EventLog.log("match", "face matched, waiting for liveness confirmation")
            }
            waitingForLiveness = true
            setHint(Self.livenessHint)
        case .notRecognized:
            EventLog.log("match", String(format: "NOT RECOGNIZED · best centroid %.3f", bestSimilarity ?? 0))
            fail("Не узнал")
        case .timedOut:
            EventLog.log("match", "timed out · last issue: \(analysis.issue?.message ?? "none") · waiting for liveness: \(waitingForLiveness)")
            fail(waitingForLiveness ? "Поверни голову чуть сильнее" : "Лицо не найдено")
        case .pending:
            switch analysis.issue {
            case .tooFar?: setHint("Подвинься ближе")
            case .visionError?, .embedError?: setHint(analysis.issue!.message)
            default: setHint(waitingForLiveness ? Self.livenessHint : "Смотрю…")
            }
        }
    }

    private func setHint(_ hint: String) {
        if phase != .scanning(hint) { phase = .scanning(hint) }
    }

    private func succeed() {
        logLivenessSummary(outcome: "success")
        stopStream()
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
        EventLog.log("scan", "failed: \(message) · \(elapsed)")
        logLivenessSummary(outcome: "failure")
        stopStream()
        failureCount += 1
        PeekSettings.haptic(.generic)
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

    static let livenessHint = "Поверни голову влево-вправо"

    private func recordLivenessStats(_ frame: LivenessFrame) {
        maxDeviceOverlap = max(maxDeviceOverlap, frame.deviceOverlapFraction ?? 0)
        maxGlare = max(maxGlare, LivenessCues.glossGlare(frame).level)
        if let d = LivenessScoring.poseDepthDetail(liveness.frames),
           d.pairs >= 6, d.yawRangeDegrees >= (bestDepth?.yawRangeDegrees ?? 0) {
            bestDepth = d
        }
    }

    /// Raw liveness numbers for tuning thresholds on real attempts (own face vs. photo).
    private func logLivenessSummary(outcome: String) {
        guard PeekSettings.liveness != .off else { return }
        let snapshot = liveness.lastSnapshot
        let depth = bestDepth.map {
            String(format: "yaw range %.1f° · r %+.2f · slope %+.3f · n %d", $0.yawRangeDegrees, $0.correlation, $0.slope, $0.pairs)
        } ?? "no usable head turn"
        EventLog.log("liveness", String(
            format: "summary (%@) · frames %d · depth: %@ · blink(ignored): %@ · device overlap max %.2f · glare max %.3f · decision %@",
            outcome, snapshot.frameCount, depth, snapshot.state(for: .blink).hasFired ? "yes" : "no",
            maxDeviceOverlap, maxGlare, String(describing: snapshot.decision)))
    }

    // MARK: Logging helpers

    private var elapsed: String { String(format: "%.1fs", Date().timeIntervalSince(scanStartedAt)) }
    private var contextName: String { Self.name(of: context) }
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
