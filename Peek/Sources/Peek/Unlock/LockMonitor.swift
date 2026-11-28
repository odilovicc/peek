// Lock / sleep / wake signals. Event handling adapted from Glance's LockMonitor (MIT).
//
// Notifications are only TRIGGERS: any process can post them and they can arrive late around
// sleep. The authoritative "is the screen locked right now" answer comes from the window server
// session dictionary and is re-checked right before a password is ever typed.

import AppKit
import CoreGraphics

@MainActor
final class LockMonitor {
    enum Event { case locked, unlocked, wake }

    /// True from willSleep until the next wake: `screenIsLocked` fires ~150 ms before sleep
    /// finishes, so a lock during that window must wait for the wake instead.
    private(set) var isSleeping = false
    var onEvent: ((Event) -> Void)?

    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    func start() {
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, "com.apple.screenIsLocked") { $0.onEvent?(.locked) }
        observe(distributed, "com.apple.screenIsUnlocked") { $0.onEvent?(.unlocked) }
        observe(distributed, "com.apple.screensaver.didstop") { $0.onEvent?(.wake) }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification.rawValue) { $0.isSleeping = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification.rawValue) { $0.didWake() }
        observe(workspace, NSWorkspace.didWakeNotification.rawValue) { $0.didWake() }
    }

    private func didWake() {
        isSleeping = false
        onEvent?(.wake)
    }

    private func observe(_ center: NotificationCenter, _ name: String, _ handler: @escaping (LockMonitor) -> Void) {
        let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { handler(self) } }
        }
        tokens.append((center, token))
    }

    /// Authoritative lock state from the window server. Fails closed (false → never type a password).
    nonisolated static func isScreenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
