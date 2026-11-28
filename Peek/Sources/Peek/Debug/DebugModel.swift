// Diagnostics window: live analysis from the shared FaceStream, match against the vault, vault controls.

import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class DebugModel {
    let core: PeekCore
    private(set) var match: FaceMatch?
    private(set) var message: String?
    var threshold: Float = FaceMatcher.defaultThreshold
    private var streamID: UUID?

    init(core: PeekCore) { self.core = core }

    var camera: CameraManager { core.camera }
    var vault: Vault { core.vault }
    var latest: FrameAnalysis { core.faces.latest }
    var analysesPerSecond: Int { core.faces.analysesPerSecond }
    var modelError: String? { core.modelError }
    var isStreaming: Bool { streamID != nil }

    var identityCount: Int { vault.contents?.identities.count ?? 0 }
    var sampleCount: Int { vault.contents?.identities.reduce(0) { $0 + $1.samples.count } ?? 0 }
    var hasPassword: Bool { vault.contents?.password?.isEmpty == false }

    func startCamera() {
        guard streamID == nil else { return }
        streamID = core.faces.subscribe { [weak self] _ in self?.updateMatch() }
    }

    func stopCamera() {
        core.faces.unsubscribe(streamID)
        streamID = nil
        match = nil
    }

    private func updateMatch() {
        guard let embedding = latest.embedding, let identities = vault.contents?.identities,
              let model = core.modelIdentifier else {
            match = nil
            return
        }
        match = FaceMatcher.bestMatch(for: embedding, in: identities, modelIdentifier: model, threshold: threshold)
    }

    // MARK: Vault actions

    func createVault() { run { try await self.vault.create() } }
    func unlockVault() { run { try await self.vault.unlock() } }
    func lockVault() { vault.lock(); match = nil }

    func resetVault() {
        run {
            try self.vault.reset()
            self.match = nil
        }
    }

    func setPassword(_ password: String) {
        run {
            guard !password.isEmpty else { throw VaultError.corrupted("пустой пароль") }
            try self.vault.update { $0.password = Data(password.utf8) }
            self.message = "Пароль сохранён"
        }
    }

    func captureSample() {
        run {
            guard let embedding = self.latest.embedding, let model = self.core.modelIdentifier else {
                throw VaultError.corrupted(self.latest.issue?.message ?? "в кадре нет пригодного лица")
            }
            let sample = FaceSample(embedding: embedding, pose: "debug", quality: self.latest.quality, capturedAt: Date())
            try self.vault.update { contents in
                if let i = contents.identities.firstIndex(where: { $0.name == "Я" }) {
                    contents.identities[i].samples.append(sample)
                } else {
                    contents.identities.append(FaceIdentity(name: "Я", samples: [sample], modelIdentifier: model))
                }
            }
            self.message = "Сэмпл добавлен (всего \(self.sampleCount))"
        }
    }

    func clearFaces() {
        run {
            try self.vault.update { $0.identities = [] }
            self.match = nil
            self.message = "Лица удалены"
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                message = nil
                try await action()
            } catch {
                message = "❌ \(error.localizedDescription)"
            }
        }
    }
}
