import Foundation
import Testing
@testable import Peek

/// Decision rules of the liveness evaluator (cue math itself is Glance's, validated there).
@Suite struct LivenessEvaluatorTests {
    private func readings(_ cues: [LivenessCue: Float]) -> [LivenessCue: CueReading] {
        cues.mapValues { CueReading(level: $0, confidence: 1) }
    }

    @Test func lightConfirmsAfterMinimumFramesWithoutDenial() {
        var e = LivenessEvaluator(mode: .light)
        #expect(e.observe([:]).decision == .pending)
        #expect(e.observe([:]).decision == .pending)
        #expect(e.observe([:]).decision == .confirmed(by: nil))
    }

    @Test func heavyNeedsAConfirmCue() {
        var e = LivenessEvaluator(mode: .heavy)
        for _ in 0..<10 { #expect(e.observe([:]).decision == .pending) }
        #expect(e.observe(readings([.blink: 1])).decision == .confirmed(by: .blink))
    }

    @Test func deviceDenialOverridesConfirmation() {
        var e = LivenessEvaluator(mode: .heavy)
        _ = e.observe(readings([.blink: 1]))
        var last = LivenessDecision.pending
        for _ in 0..<3 { last = e.observe(readings([.deviceDetected: 0.6])).decision }
        #expect(last == .denied(by: .deviceDetected))
    }

    @Test func lowConfidenceReadingsAbstain() {
        var e = LivenessEvaluator(mode: .heavy)
        for _ in 0..<5 {
            _ = e.observe([.deviceDetected: CueReading(level: 1, confidence: 0)])
        }
        #expect(!e.observe([:]).decision.isDenied)
    }
}

@Suite struct LivenessSettingTests {
    @Test func modesMapToEvaluator() {
        #expect(LivenessSetting.off.mode == nil)
        #expect(LivenessSetting.light.mode == .light)
        #expect(LivenessSetting.heavy.mode == .heavy)
    }
}

/// The 3D head-turn cue that replaced blink as proof of life in Heavy.
@Suite struct PoseDepthTests {
    /// `depth` = how far the nose sits in front of the eye plane (in interocular units). 0 = a flat picture.
    private func window(depth: Double, yawsDegrees: [Double], jitter: [Double] = []) -> [LivenessFrame] {
        let t0 = Date(timeIntervalSince1970: 0)
        return yawsDegrees.enumerated().map { i, deg in
            let yaw = deg * .pi / 180
            let noise = jitter.isEmpty ? 0 : jitter[i % jitter.count]
            return LivenessFrame(timestamp: t0.addingTimeInterval(Double(i) * 0.15), landmarks: [],
                                 interocularDistance: 60, yaw: Float(yaw),
                                 leftEyeAspectRatio: 0.3, rightEyeAspectRatio: 0.3,
                                 noseOffsetRatio: CGFloat(0.02 + depth * tan(yaw) + noise),
                                 hasReliableLandmarks: true, deviceOverlapFraction: nil)
        }
    }

    private let turn: [Double] = [-10, -6, -2, 2, 6, 10, 6, 0, -6]
    private let landmarkNoise: [Double] = [0.004, -0.006, 0.003, -0.002, 0.005, -0.004]

    @Test func realHeadTurnConfirms() {
        let r = LivenessScoring.poseDepthConsistency(window(depth: 0.3, yawsDegrees: turn, jitter: landmarkNoise))
        #expect(r.confidence > 0)
        #expect(r.level == 1)
    }

    @Test func tiltedPhotoDoesNotConfirm() {
        // Vision may still report a yaw change for a tilted picture, but the nose never moves
        // relative to the eyes — slope ≈ 0 even when noise happens to correlate.
        let r = LivenessScoring.poseDepthConsistency(window(depth: 0, yawsDegrees: turn, jitter: landmarkNoise))
        #expect(r.level == 0)
    }

    @Test func noTurnAbstains() {
        let r = LivenessScoring.poseDepthConsistency(window(depth: 0.3, yawsDegrees: [0, 1, 0, -1, 0, 1, 0]))
        #expect(r == .none)
    }

    @Test func tooFewFramesAbstain() {
        let r = LivenessScoring.poseDepthConsistency(window(depth: 0.3, yawsDegrees: [-10, 0, 10]))
        #expect(r == .none)
    }

    @Test func heavyIgnoresBlink() {
        var e = LivenessEvaluator(mode: .heavy, enabledCues: UnlockCoordinator.heavyCues)
        for _ in 0..<5 { #expect(e.observe([.blink: CueReading(level: 1, confidence: 1)]).decision == .pending) }
        var last = LivenessDecision.pending
        for _ in 0..<2 { last = e.observe([.depthPose: CueReading(level: 1, confidence: 1)]).decision }
        #expect(last == .confirmed(by: .depthPose))
    }
}
