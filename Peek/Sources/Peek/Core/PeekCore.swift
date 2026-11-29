// App-wide services: one camera, one analyzer, one vault. Consumers (onboarding, diagnostics,
// later the lock-screen scanner) subscribe to `FaceStream`; the camera runs only while someone listens.

import Foundation
import Observation

@MainActor
@Observable
final class PeekCore {
    let camera = CameraManager()
    let vault = Vault()
    let analyzer: FaceAnalyzer?
    let modelError: String?
    let faces: FaceStream
    let alerts = AlertCenter()

    init() {
        do {
            analyzer = FaceAnalyzer(embedder: try ArcFaceEmbedder())
            modelError = nil
        } catch {
            analyzer = nil
            modelError = error.localizedDescription
        }
        faces = FaceStream(camera: camera, analyzer: analyzer)
        vault.sessionDuration = TimeInterval(PeekSettings.sessionHours * 3600)
    }

    var modelIdentifier: String? { analyzer?.embedder.modelIdentifier }

    /// Enrolled + password stored — the unlock path has everything it needs (once the session is open).
    var isSetUp: Bool {
        guard let contents = vault.contents else { return false }
        return contents.password?.isEmpty == false && !contents.identities.isEmpty
    }
}

@MainActor
@Observable
final class FaceStream {
    private(set) var latest = FrameAnalysis()
    private(set) var analysesPerSecond = 0
    private(set) var isRunning = false

    private let camera: CameraManager
    private let analyzer: FaceAnalyzer?
    private var listeners: [UUID: (FrameAnalysis) -> Void] = [:]
    private var livenessListeners: Set<UUID> = []
    private var busy = false
    private var countThisSecond = 0
    private var secondStartedAt = Date()

    init(camera: CameraManager, analyzer: FaceAnalyzer?) {
        self.camera = camera
        self.analyzer = analyzer
        camera.onFrame = { [weak self] frame in self?.handle(frame) }
    }

    /// Starts the camera on the first subscriber.
    /// - withLiveness: also extract liveness features (device bezel, glare, landmarks) — costs extra CPU per frame.
    func subscribe(withLiveness: Bool = false, _ handler: @escaping (FrameAnalysis) -> Void) -> UUID {
        let id = UUID()
        listeners[id] = handler
        if withLiveness { livenessListeners.insert(id) }
        if !isRunning {
            isRunning = true
            Task { await camera.start() }
        }
        return id
    }

    /// Stops the camera after the last subscriber leaves.
    func unsubscribe(_ id: UUID?) {
        guard let id, listeners.removeValue(forKey: id) != nil else { return }
        livenessListeners.remove(id)
        if listeners.isEmpty {
            isRunning = false
            camera.stop()
            latest = FrameAnalysis()
        }
    }

    private func handle(_ frame: CameraFrame) {
        guard !busy, isRunning, let analyzer else { return }
        busy = true
        let wantsLiveness = !livenessListeners.isEmpty
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> FrameAnalysis in
                var result = analyzer.analyze(frame.image)
                result.frame = frame
                if wantsLiveness, let face = result.face {
                    let crop = CameraManager.renderCrop(from: frame, imageRect: face.boundingBox)
                    result.liveness = LivenessFeatureExtractor.extract(
                        face: face, alignmentTier: result.alignmentTier, frame: frame.image, faceCrop: crop)
                }
                return result
            }.value
            busy = false
            guard isRunning else { return }
            latest = result
            tickRate()
            for listener in listeners.values { listener(result) }
        }
    }

    private func tickRate() {
        countThisSecond += 1
        if Date().timeIntervalSince(secondStartedAt) >= 1 {
            analysesPerSecond = countThisSecond
            countThisSecond = 0
            secondStartedAt = Date()
        }
    }
}
