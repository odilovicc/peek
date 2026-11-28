import Foundation
import Testing
@testable import Peek

@Suite struct UnlockDeciderTests {
    private let t0 = Date(timeIntervalSince1970: 0)
    private let me = FaceMatch(identityID: UUID(), name: "Я", centroidSimilarity: 0.9, maxSampleSimilarity: 0.9, isMatch: true)
    private let stranger = FaceMatch(identityID: UUID(), name: "Я", centroidSimilarity: 0.2, maxSampleSimilarity: 0.25, isMatch: false)

    @Test func needsTwoConsecutiveMatches() {
        var d = UnlockDecider(now: t0)
        #expect(d.feed(match: me, now: t0 + 0.1) == .pending)
        #expect(d.feed(match: me, now: t0 + 0.2) == .matched(me))
    }

    @Test func gapResetsStreak() {
        var d = UnlockDecider(now: t0)
        _ = d.feed(match: me, now: t0 + 0.1)
        _ = d.feed(match: nil, now: t0 + 0.2)
        #expect(d.feed(match: me, now: t0 + 0.3) == .pending)
    }

    @Test func briefWrongFaceIsTolerated() {
        var d = UnlockDecider(now: t0)
        _ = d.feed(match: stranger, now: t0 + 0.1)     // still turning toward the screen
        _ = d.feed(match: stranger, now: t0 + 1.5)
        _ = d.feed(match: me, now: t0 + 1.6)
        #expect(d.feed(match: me, now: t0 + 1.7) == .matched(me))
    }

    @Test func sustainedWrongFaceFails() {
        var d = UnlockDecider(now: t0)
        _ = d.feed(match: stranger, now: t0 + 0.1)
        #expect(d.feed(match: stranger, now: t0 + 1.0) == .pending)
        #expect(d.feed(match: stranger, now: t0 + 2.2) == .notRecognized)
    }

    @Test func noFaceTimesOut() {
        var d = UnlockDecider(now: t0)
        #expect(d.feed(match: nil, now: t0 + 7.9) == .pending)
        #expect(d.feed(match: nil, now: t0 + 8.0) == .timedOut)
    }
}
