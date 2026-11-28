import Foundation
import Testing
@testable import Peek

@Suite struct UnlockDeciderTests {
    private let t0 = Date(timeIntervalSince1970: 0)
    private func face(_ sim: Float, threshold: Float = 0.66) -> FaceMatch {
        FaceMatch(identityID: UUID(), name: "Я", centroidSimilarity: sim, maxSampleSimilarity: sim, isMatch: sim >= threshold)
    }
    private var me: FaceMatch { face(0.9) }
    private var stranger: FaceMatch { face(0.2) }

    @Test func needsTwoConsecutiveMatches() {
        var d = UnlockDecider(now: t0)
        #expect(d.feed(match: me, now: t0 + 0.1) == .pending)
        if case .matched = d.feed(match: me, now: t0 + 0.2) {} else { Issue.record("expected match") }
    }

    @Test func gapResetsStreak() {
        var d = UnlockDecider(now: t0)
        _ = d.feed(match: me, now: t0 + 0.1)
        _ = d.feed(match: nil, now: t0 + 0.2)
        #expect(d.feed(match: me, now: t0 + 0.3) == .pending)
    }

    @Test func matchStaysValidWhileTurningHead() {
        var d = UnlockDecider(now: t0)
        _ = d.feed(match: me, now: t0 + 0.1)
        _ = d.feed(match: me, now: t0 + 0.2)
        // Turning the head for liveness: similarity drops into the uncertain zone.
        if case .matched = d.feed(match: face(0.55), now: t0 + 1.5) {} else { Issue.record("match should persist") }
        if case .matched = d.feed(match: face(0.5), now: t0 + 3.1) {} else { Issue.record("match should persist") }
        #expect(d.feed(match: face(0.5), now: t0 + 3.3) == .pending)   // expired after 3 s
    }

    @Test func uncertainZoneNeverFailsAsStranger() {
        // Regression (journal 00:19:25): owner turning the head, best 0.767 but frames ~0.6 → "Не узнал".
        var d = UnlockDecider(now: t0)
        for i in 0..<30 {
            #expect(d.feed(match: face(0.6), now: t0 + Double(i) * 0.2) != .notRecognized)
        }
    }

    @Test func sustainedStrangerFails() {
        var d = UnlockDecider(now: t0)
        _ = d.feed(match: stranger, now: t0 + 0.1)
        #expect(d.feed(match: stranger, now: t0 + 1.0) == .pending)
        #expect(d.feed(match: stranger, now: t0 + 2.2) == .notRecognized)
    }

    @Test func briefStrangerIsTolerated() {
        var d = UnlockDecider(now: t0)
        _ = d.feed(match: stranger, now: t0 + 0.1)
        _ = d.feed(match: stranger, now: t0 + 1.5)
        _ = d.feed(match: me, now: t0 + 1.6)
        if case .matched = d.feed(match: me, now: t0 + 1.7) {} else { Issue.record("expected match") }
    }

    @Test func noFaceTimesOut() {
        var d = UnlockDecider(now: t0)
        #expect(d.feed(match: nil, now: t0 + 7.9) == .pending)
        #expect(d.feed(match: nil, now: t0 + 8.0) == .timedOut)
    }
}
