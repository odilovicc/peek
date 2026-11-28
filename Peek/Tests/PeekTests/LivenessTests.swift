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
