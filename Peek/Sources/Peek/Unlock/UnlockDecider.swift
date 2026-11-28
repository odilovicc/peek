// Pure decision logic for one scan. Wrong-face grace idea from Glance (MIT).
//
// Three similarity zones (tuned on 2026-11-29 journal data):
//   ≥ match threshold  → you
//   strangerThreshold…threshold → uncertain (turned head, bad light) — neither counts
//   < strangerThreshold → clearly someone else
// Heavy liveness asks the user to turn the head, which drops similarity into the uncertain zone;
// counting those frames as "wrong face" made Peek reject its own owner.

import Foundation

struct UnlockDecider {
    struct Config {
        /// Consecutive matching frames required (one lucky frame is not enough).
        var requiredMatches = 2
        /// Below this centroid similarity a face is treated as a stranger.
        var strangerThreshold: Float = 0.45
        /// Sustained stranger frames for this long → "not recognized".
        var wrongFaceGrace: TimeInterval = 2
        /// A confirmed match stays valid this long while liveness catches up.
        var matchValidity: TimeInterval = 3
        /// Give up if nothing conclusive happened by then.
        var timeout: TimeInterval = 8
    }

    enum Decision: Equatable {
        case pending
        /// The face matched recently (within `matchValidity`) — caller still needs liveness.
        case matched(FaceMatch)
        case notRecognized
        case timedOut
    }

    let config: Config
    let startedAt: Date
    private var streak = 0
    private var strangerSince: Date?
    private var lastMatch: (match: FaceMatch, at: Date)?

    init(config: Config = Config(), now: Date = Date()) {
        self.config = config
        startedAt = now
    }

    /// `match` is nil when the frame had no usable face.
    mutating func feed(match: FaceMatch?, now: Date = Date()) -> Decision {
        if let match, match.isMatch {
            strangerSince = nil
            streak += 1
            if streak >= config.requiredMatches { lastMatch = (match, now) }
        } else {
            streak = 0
            if let match, match.centroidSimilarity < config.strangerThreshold {
                if strangerSince == nil { strangerSince = now }
                if now.timeIntervalSince(strangerSince!) >= config.wrongFaceGrace { return .notRecognized }
            } else if match != nil {
                strangerSince = nil   // uncertain zone: you, turned away or badly lit
            }
        }
        if let lastMatch, now.timeIntervalSince(lastMatch.at) <= config.matchValidity {
            return .matched(lastMatch.match)
        }
        return now.timeIntervalSince(startedAt) >= config.timeout ? .timedOut : .pending
    }
}
