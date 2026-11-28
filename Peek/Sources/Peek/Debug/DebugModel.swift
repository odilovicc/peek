// Drives the milestone-2 debug window: camera → analyzer → matcher, plus vault controls.

import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class DebugModel {
    let camera = CameraManager()
    let vault = Vault()

    private(set) var analyzer: FaceAnalyzer?
    private(set) var modelError: String?
    private(set) var latest = FrameAnalysis()
    private(set) var match: FaceMatch?
    private(set) var analysesPerSecond = 0
    private(set) var message: String?
    var threshold: Float = FaceMatcher.defaultThreshold

    private var busy = false
    private var countThisSecond = 0
    private var secondStartedAt = Date()

    init() {
        do {
            analyzer = FaceAnalyzer(embedder: try ArcFaceEmbedder())
        } catch {
            modelError = error.localizedDescription
        }
        camera.onFrame = { [weak self] frame in self?.handle(frame) }
    }

    var identityCount: Int { vault.contents?.identities.count ?? 0 }
    var sampleCount: Int { vault.contents?.identities.reduce(0) { $0 + $1.samples.count } ?? 0 }
    var hasPassword: Bool { vault.contents?.password?.isEmpty == false }

    func startCamera() { Task { await camera.start() } }
    func stopCamera() { camera.stop() }

    private func handle(_ frame: CameraFrame) {
        guard !busy, let analyzer else { return }
        busy = true
        let image = frame.image
        Task {
            let result = await Task.detached(priority: .userInitiated) { analyzer.analyze(image) }.value
            self.latest = result
            self.updateMatch()
            self.tickRate()
            self.busy = false
        }
    }

    private func updateMatch() {
        guard let embedding = latest.embedding, let identities = vault.contents?.identities, let analyzer else {
            match = nil
            return
        }
        match = FaceMatcher.bestMatch(for: embedding, in: identities,
                                      modelIdentifier: analyzer.embedder.modelIdentifier, threshold: threshold)
    }

    private func tickRate() {
        countThisSecond += 1
        if Date().timeIntervalSince(secondStartedAt) >= 1 {
            analysesPerSecond = countThisSecond
            countThisSecond = 0
            secondStartedAt = Date()
        }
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

    /// Adds the current frame's embedding as a sample of the single debug identity.
    func captureSample() {
        run {
            guard let embedding = self.latest.embedding, let analyzer = self.analyzer else {
                throw VaultError.corrupted(self.latest.issue?.message ?? "в кадре нет пригодного лица")
            }
            let sample = FaceSample(embedding: embedding, pose: "debug", quality: self.latest.quality, capturedAt: Date())
            try self.vault.update { contents in
                if let i = contents.identities.firstIndex(where: { $0.name == "Я" }) {
                    contents.identities[i].samples.append(sample)
                } else {
                    contents.identities.append(FaceIdentity(name: "Я", samples: [sample],
                                                            modelIdentifier: analyzer.embedder.modelIdentifier))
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
