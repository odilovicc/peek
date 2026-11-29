// "Someone touched the keyboard or trackpad on the lock screen" → scan. Without this an intruder
// typing password guesses after a manual lock would never be in front of a running camera.

import CoreGraphics
import Foundation

struct InputTrigger {
    /// Right after locking, the keys of ⌃⌘Q and the hand leaving the Mac must not unlock it again.
    var grace: TimeInterval = 4
    /// Pause after a finished scan before input can start another.
    var cooldown: TimeInterval = 8

    private let lockedAt: Date
    private var lastSeenInput: Date
    private var notBefore: Date

    init(lockedAt: Date) {
        self.lockedAt = lockedAt
        lastSeenInput = lockedAt
        notBefore = lockedAt
    }

    /// - idle: seconds since the last hardware input event. True when NEW input arrived and a scan may start.
    mutating func update(idle: TimeInterval, now: Date) -> Bool {
        let inputAt = now.addingTimeInterval(-idle)
        guard inputAt.timeIntervalSince(lastSeenInput) > 0.2 else { return false }
        lastSeenInput = inputAt
        return inputAt.timeIntervalSince(lockedAt) > grace && now >= notBefore
    }

    mutating func scanEnded(now: Date) { notBefore = now.addingTimeInterval(cooldown) }

    static var systemIdle: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
    }
}
