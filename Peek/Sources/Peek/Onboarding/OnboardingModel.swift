// Onboarding flow inside the island: welcome → permissions → face scan → Mac password → done.

import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class OnboardingModel {
    enum Step: Equatable { case welcome, permissions, scan, password, done }

    private(set) var step: Step = .welcome
    private(set) var cameraGranted = Permissions.camera == .granted
    private(set) var accessibilityGranted = Permissions.accessibility
    private(set) var session = EnrollmentSession()
    private(set) var scanFinished = false
    var password = ""
    private(set) var passwordError: String?
    private(set) var isSaving = false

    let core: PeekCore
    /// Called when the flow ends (finished or cancelled); the owner collapses the island.
    var onFinish: (() -> Void)?
    /// Called whenever the island should change size.
    var onResize: ((CGSize) -> Void)?

    private var streamID: UUID?
    private var pollTask: Task<Void, Never>?

    init(core: PeekCore) { self.core = core }

    var size: CGSize {
        let top = NotchGeometry.preferred().contentTopPadding
        let body: CGSize = switch step {
        case .welcome: CGSize(width: 440, height: 184)
        case .permissions: CGSize(width: 470, height: 244)
        case .scan: CGSize(width: 400, height: 372)
        case .password: CGSize(width: 470, height: 206)
        case .done: CGSize(width: 320, height: 184)
        }
        return CGSize(width: body.width, height: body.height + top)
    }

    var canContinueFromPermissions: Bool { cameraGranted && accessibilityGranted }

    // MARK: Navigation

    func begin() {
        go(to: canContinueFromPermissions ? .scan : .permissions)
    }

    func cancel() {
        teardown()
        onFinish?()
    }

    private func go(to next: Step) {
        if step == .permissions { stopPolling() }
        step = next
        onResize?(size)
        switch next {
        case .permissions: startPolling()
        case .scan: startScan()
        default: break
        }
    }

    // MARK: Permissions

    func grantCamera() { Task { await Permissions.requestCamera(); refreshPermissions() } }
    func grantAccessibility() { Permissions.requestAccessibility() }
    func continueFromPermissions() { if canContinueFromPermissions { go(to: .scan) } }

    private func refreshPermissions() {
        cameraGranted = Permissions.camera == .granted
        accessibilityGranted = Permissions.accessibility
    }

    private func startPolling() {
        refreshPermissions()
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.refreshPermissions()
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: Scan

    private func startScan() {
        session = EnrollmentSession()
        scanFinished = false
        streamID = core.faces.subscribe { [weak self] analysis in self?.consume(analysis) }
    }

    private func consume(_ analysis: FrameAnalysis) {
        guard step == .scan, !scanFinished else { return }
        switch session.feed(analysis) {
        case .poseCompleted:
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        case .completed:
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            scanFinished = true
            core.faces.unsubscribe(streamID)
            streamID = nil
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                go(to: .password)
            }
        default:
            break
        }
    }

    func restartScan() {
        core.faces.unsubscribe(streamID)
        startScan()
    }

    // MARK: Password

    func savePassword() {
        guard !isSaving else { return }
        let typed = password
        guard !typed.isEmpty else { passwordError = "Введи пароль"; return }
        guard let model = core.modelIdentifier else { passwordError = core.modelError; return }
        isSaving = true
        passwordError = nil
        Task {
            defer { isSaving = false }
            guard await PasswordVerifier.verify(typed) else {
                EventLog.log("setup", "password verification failed")
                passwordError = "Неверный пароль"
                return
            }
            do {
                switch core.vault.state {
                case .missing: try await core.vault.create(reason: "сохранить лицо и пароль в Peek")
                case .locked: try await core.vault.unlock(reason: "сохранить лицо и пароль в Peek")
                case .unlocked: if !core.vault.isUnlocked { try await core.vault.unlock(reason: "сохранить лицо и пароль в Peek") }
                }
                let identity = FaceIdentity(name: "Я", samples: session.samples, modelIdentifier: model)
                try core.vault.update {
                    $0.password = Data(typed.utf8)
                    $0.identities = [identity]
                }
                EventLog.log("setup", "enrollment saved: \(session.samples.count) samples, baseline pitch \(String(format: "%+.2f", session.baseline.pitch))")
                password = ""
                go(to: .done)
                try? await Task.sleep(for: .seconds(1.8))
                teardown()
                onFinish?()
            } catch {
                passwordError = error.localizedDescription
            }
        }
    }

    // MARK: Teardown

    func teardown() {
        stopPolling()
        core.faces.unsubscribe(streamID)
        streamID = nil
        password = ""
    }
}
