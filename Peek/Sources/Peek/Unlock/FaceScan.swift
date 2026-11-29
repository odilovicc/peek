// One face scan: camera frames → identity match + liveness → a single outcome.
// Shared by the lock-screen/system-prompt unlocker and the app lock, so both apply the same rules.

import Foundation

@MainActor
final class FaceScan {
    enum Outcome: Equatable {
        case matched
        case stranger
        case spoof
        case noFace
        case weakTurn

        var message: String {
            switch self {
            case .matched: return "Привет!"
            case .stranger: return "Не узнал"
            case .spoof: return "Похоже на фото или экран"
            case .noFace: return "Лицо не найдено"
            case .weakTurn: return "Поверни голову чуть сильнее"
            }
        }

        /// Someone else (or a fake) was in front of the camera — counts as a failed attempt.
        var isIntrusion: Bool { self == .stranger || self == .spoof }
    }

    static let livenessHint = "Поверни голову влево-вправо"

    /// Liveness cues in use (tuned on 2026-11-29 journal data):
    /// • blink excluded — a phone photo passed via a false blink (landmark jitter);
    /// • glare excluded — fired on the owner's glasses (0.07–0.12) but not on photos (≤ 0.05);
    /// • device bezel kept — 0.89–1.00 on photos, ≤ 0.24 single frames on the owner;
    /// • depth-pose is the proof of life — a flat picture keeps the nose fixed relative to the eyes.
    static let heavyCues: Set<LivenessCue> = [.deviceDetected, .depthPose]

    var onHint: ((String) -> Void)?
    var onFinish: ((Outcome) -> Void)?

    private let core: PeekCore
    private let label: String
    private var streamID: UUID?
    private var timeoutTask: Task<Void, Never>?
    private var decider = UnlockDecider()
    private let liveness = LivenessAnalyzer(windowDuration: 3)
    private var livenessConfirmed = false
    private var waitingForLiveness = false
    private var startedAt = Date()
    // Logged for threshold tuning.
    private var bestSimilarity: Float?
    private var bestDepth: LivenessScoring.PoseDepthDetail?
    private var maxDeviceOverlap: CGFloat = 0
    private var maxGlare: Float = 0
    private var finished = false
    /// Largest, sharpest face seen — the photo sent if this turns out to be an intruder.
    private var bestShot: (frame: CameraFrame, score: Float)?

    /// - label: what is being unlocked, for the journal.
    init(core: PeekCore, label: String) {
        self.core = core
        self.label = label
    }

    func start() {
        decider = UnlockDecider(config: .init(timeout: PeekSettings.scanTimeout))
        let mode = PeekSettings.liveness.mode
        liveness.modeProvider = { mode ?? .light }
        liveness.enabledCuesProvider = { Self.heavyCues }
        livenessConfirmed = mode == nil
        startedAt = Date()
        EventLog.log("scan", "start · context: \(label) · liveness: \(PeekSettings.liveness.rawValue)")
        streamID = core.faces.subscribe(withLiveness: mode != nil) { [weak self] analysis in self?.consume(analysis) }
        timeoutTask = Task { [weak self] in
            // Backstop: no frames at all, or a match that never got liveness confirmation.
            try? await Task.sleep(for: .seconds(PeekSettings.scanTimeout + 4))
            guard let self, !Task.isCancelled else { return }
            self.finish(self.waitingForLiveness ? .weakTurn : .noFace)
        }
    }

    /// Stops without reporting an outcome.
    func cancel() {
        finished = true
        timeoutTask?.cancel()
        core.faces.unsubscribe(streamID)
        streamID = nil
    }

    private func consume(_ analysis: FrameAnalysis) {
        guard !finished else { return }

        if let frame = analysis.frame, analysis.face != nil {
            let score = (analysis.widthFraction ?? 0) * (0.5 + (analysis.quality ?? 0))
            if score >= (bestShot?.score ?? 0) { bestShot = (frame, score) }
        }

        // Liveness is fed every frame with a face, matched or not — an independent gate.
        if !livenessConfirmed, let frame = analysis.liveness {
            let decision = liveness.observe(frame).decision
            record(frame)
            switch decision {
            case .denied(let cue):
                EventLog.log("liveness", "DENIED by \(cue.title)")
                return finish(.spoof)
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
        if let match { bestSimilarity = max(bestSimilarity ?? -1, match.centroidSimilarity) }

        switch decider.feed(match: match) {
        case .matched(let m) where livenessConfirmed:
            EventLog.log("match", String(format: "MATCH %@ · centroid %.3f · best sample %.3f · %@", m.name, m.centroidSimilarity, m.maxSampleSimilarity, elapsed))
            finish(.matched)
        case .matched:
            if !waitingForLiveness { EventLog.log("match", "face matched, waiting for liveness confirmation") }
            waitingForLiveness = true
            onHint?(Self.livenessHint)
        case .notRecognized:
            EventLog.log("match", String(format: "NOT RECOGNIZED · best centroid %.3f", bestSimilarity ?? 0))
            finish(.stranger)
        case .timedOut:
            EventLog.log("match", "timed out · last issue: \(analysis.issue?.message ?? "none") · waiting for liveness: \(waitingForLiveness)")
            finish(waitingForLiveness ? .weakTurn : .noFace)
        case .pending:
            switch analysis.issue {
            case .tooFar?: onHint?("Подвинься ближе")
            case .visionError?, .embedError?: onHint?(analysis.issue!.message)
            default: onHint?(waitingForLiveness ? Self.livenessHint : "Смотрю…")
            }
        }
    }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        if outcome != .matched { EventLog.log("scan", "failed: \(outcome.message) · \(elapsed)") }
        logLivenessSummary(outcome: outcome == .matched ? "success" : "failure")
        cancel()
        if outcome.isIntrusion, let shot = bestShot, let jpeg = CameraManager.jpeg(from: shot.frame) {
            core.alerts.report(outcome == .spoof ? .spoof : .stranger, place: Self.place(for: label), jpeg: jpeg)
        }
        bestShot = nil
        onFinish?(outcome)
    }

    static func place(for label: String) -> String {
        if label == "lock screen" { return "Экран блокировки" }
        if label.hasPrefix("app ") { return "Приложение \(label.dropFirst(4))" }
        return "Системное окно пароля"
    }

    private var elapsed: String { String(format: "%.1fs", Date().timeIntervalSince(startedAt)) }

    private func record(_ frame: LivenessFrame) {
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
}
