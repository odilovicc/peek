// Pure decision logic for one lock-screen scan. Wrong-face grace idea from Glance (MIT).

import Foundation

struct UnlockDecider {
    struct Config {
        /// Consecutive matching frames required (one lucky frame is not enough).
        var requiredMatches = 2
        /// A sustained non-match for this long means "someone else" (a wake often catches the
        /// owner still looking away, so a few early wrong frames must not fail the scan).
        var wrongFaceGrace: TimeInterval = 2
        /// Give up if nothing conclusive happened by then.
        var timeout: TimeInterval = 8
    }

    enum Decision: Equatable {
        case pending
        case matched(FaceMatch)
        case notRecognized
        case timedOut
    }

    let config: Config
    let startedAt: Date
    private var streak = 0
    private var wrongSince: Date?

    init(config: Config = Config(), now: Date = Date()) {
        self.config = config
        startedAt = now
    }

    /// `match` is nil when the frame had no usable face; `isMatch == false` means a face that isn't you.
    mutating func feed(match: FaceMatch?, now: Date = Date()) -> Decision {
        if let match, match.isMatch {
            wrongSince = nil
            streak += 1
            if streak >= config.requiredMatches { return .matched(match) }
        } else {
            streak = 0
            if match != nil {
                if wrongSince == nil { wrongSince = now }
                if now.timeIntervalSince(wrongSince!) >= config.wrongFaceGrace { return .notRecognized }
            }
        }
        return now.timeIntervalSince(startedAt) >= config.timeout ? .timedOut : .pending
    }
}
