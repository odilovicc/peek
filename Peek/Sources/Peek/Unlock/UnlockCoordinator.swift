// Lock-screen face unlock.
//
// Triggers: waking the display while locked (lid open, key press, screensaver end) auto-scans.
// A manual lock (⌃⌘Q) only arms the island — otherwise Peek would unlock the Mac you just locked
// while still sitting in front of it. Hovering/clicking the island starts a scan.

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

    private(set) var phase: Phase = .hidden
    /// Bumped on every failure so the view can replay its shake.
    private(set) var failureCount = 0

    /// Called when the screen locks (the app cancels onboarding then).
    var onLock: (() -> Void)?

    private let core: PeekCore
    private let island: IslandController
    private let monitor = LockMonitor()
    private var streamID: UUID?
    private var timeoutTask: Task<Void, Never>?
    private var decider = UnlockDecider()

    init(core: PeekCore, island: IslandController) {
        self.core = core
        self.island = island
    }

    func start() {
        monitor.onEvent = { [weak self] event in self?.handle(event) }
        monitor.start()
    }

    // MARK: Events

    private func handle(_ event: LockMonitor.Event) {
        switch event {
        case .locked:
            onLock?()
            settleThen { $0.evaluate(autoScan: false) }
        case .wake:
            settleThen { $0.evaluate(autoScan: true) }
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

    private func evaluate(autoScan: Bool) {
        guard LockMonitor.isScreenLocked(), !monitor.isSleeping else { return }
        if case .scanning = phase { return }
        if phase == .success { return }

        if let problem = readinessProblem {
            show(.notice(problem))
            return
        }
        if autoScan { beginScan() } else if phase == .hidden { show(.armed) }
    }

    private var readinessProblem: String? {
        if core.vault.state == .missing { return "Peek не настроен" }
        if !core.vault.isUnlocked { return "Сессия Peek закрыта — войди паролем" }
        if !core.isSetUp { return "Peek не настроен до конца" }
        if Permissions.camera != .granted { return "Нет доступа к камере" }
        if !Permissions.accessibility { return "Нет Универсального доступа" }
        return nil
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
        guard LockMonitor.isScreenLocked(), readinessProblem == nil else { return }
        decider = UnlockDecider()
        show(.scanning("Смотрю…"))
        if streamID == nil {
            streamID = core.faces.subscribe { [weak self] analysis in self?.consume(analysis) }
        }
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            // Backstop in case no frames arrive at all (camera failure).
            try? await Task.sleep(for: .seconds(UnlockDecider.Config().timeout + 1))
            guard let self, !Task.isCancelled, case .scanning = self.phase else { return }
            self.fail("Лицо не найдено")
        }
    }

    private func consume(_ analysis: FrameAnalysis) {
        guard case .scanning = phase else { return }
        let match = analysis.embedding.flatMap { embedding in
            core.modelIdentifier.flatMap { model in
                FaceMatcher.bestMatch(for: embedding, in: core.vault.contents?.identities ?? [], modelIdentifier: model)
            }
        }
        switch decider.feed(match: match) {
        case .matched:
            succeed()
        case .notRecognized:
            fail("Не узнал")
        case .timedOut:
            fail("Лицо не найдено")
        case .pending:
            let hint: String = switch analysis.issue {
            case .tooFar?: "Подвинься ближе"
            case .visionError?, .embedError?: analysis.issue!.message
            default: "Смотрю…"
            }
            if phase != .scanning(hint) { phase = .scanning(hint) }
        }
    }

    private func succeed() {
        stopStream()
        show(.success)
        guard let password = core.vault.contents?.password else { return fail("Пароль не сохранён") }
        Task {
            // Re-check the authoritative state: never type the password into an unlocked desktop.
            guard LockMonitor.isScreenLocked() else { return }
            do {
                try await Task.detached { try KeystrokeInjector.typeAndReturn(password) }.value
            } catch {
                return fail(error.localizedDescription)
            }
            for _ in 0..<20 {   // up to 4 s for loginwindow to accept it
                try? await Task.sleep(for: .milliseconds(200))
                if !LockMonitor.isScreenLocked() { return }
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

    private func didUnlock() {
        stopStream()
        let wasSuccess = phase == .success
        Task {
            if wasSuccess { try? await Task.sleep(for: .milliseconds(500)) }
            phase = .hidden
            island.dismiss()
        }
        // Expired session: the user just typed their password anyway, ask for Touch ID now so the
        // next lock can be face-unlocked.
        if core.vault.state != .missing, !core.vault.isUnlocked {
            Task { try? await core.vault.unlock(reason: "включить разблокировку лицом") }
        }
    }

    // MARK: Island

    private func show(_ next: Phase) {
        let wasHidden = phase == .hidden
        phase = next
        let size = Self.size(for: next)
        if wasHidden {
            island.present(LockIslandView(coordinator: self), size: size,
                           canvas: CGSize(width: 520, height: 200), onLockScreen: true, takesKeyFocus: false)
        } else {
            island.resize(to: size)
        }
    }

    static func size(for phase: Phase) -> CGSize {
        let top = NotchGeometry.preferred().contentTopPadding
        let body: CGSize = switch phase {
        case .hidden, .armed: CGSize(width: 250, height: 44)
        case .scanning, .success: CGSize(width: 250, height: 52)
        case .failure: CGSize(width: 300, height: 58)
        case .notice: CGSize(width: 340, height: 52)
        }
        return CGSize(width: body.width, height: body.height + top)
    }
}
