import Foundation
import Testing
@testable import Peek

@Suite struct AppLockPolicyTests {
    private let policy = AppLockPolicy()
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func newAppNeedsAuth() {
        #expect(policy.needsAuth(.init(), now: t0))
    }

    @Test func grantLastsWhileInUseAndExpiresAfterFiveIdleMinutes() {
        var s = AppLockPolicy.AppState()
        policy.grant(&s, now: t0)
        #expect(!policy.needsAuth(s, now: t0 + 299))
        #expect(policy.needsAuth(s, now: t0 + 301))
        s.lastActive = t0 + 1000                       // used again later
        #expect(!policy.needsAuth(s, now: t0 + 1200))
    }

    @Test func continuousUseKeepsTheGrant() {
        // Regression (journal 17:50 → 17:56): six minutes of work in Chrome, then a Touch ID
        // dialog took focus and Peek locked Chrome again.
        var s = AppLockPolicy.AppState()
        policy.grant(&s, now: t0)
        for second in stride(from: 10.0, through: 360, by: 10) {
            policy.markInUse(&s, idle: 1, now: t0 + second)
        }
        #expect(!policy.needsAuth(s, now: t0 + 365))
    }

    @Test func walkingAwayStillExpiresEvenAfterReturningInput() {
        var s = AppLockPolicy.AppState()
        policy.grant(&s, now: t0)
        policy.markInUse(&s, idle: 500, now: t0 + 600)   // nobody touched it for a long time
        policy.markInUse(&s, idle: 0, now: t0 + 900)     // someone comes back much later
        #expect(policy.needsAuth(s, now: t0 + 901))
    }

    @Test func revokeAsksAgain() {
        var s = AppLockPolicy.AppState()
        policy.grant(&s, now: t0)
        policy.revoke(&s)
        #expect(policy.needsAuth(s, now: t0 + 1))
    }

    @Test func thirdFailureLocksOutForOneMinute() {
        var s = AppLockPolicy.AppState()
        #expect(!policy.recordFailure(&s, now: t0))
        #expect(policy.attemptsLeft(s) == 2)
        #expect(!policy.recordFailure(&s, now: t0 + 1))
        #expect(policy.recordFailure(&s, now: t0 + 2))
        #expect(policy.lockoutRemaining(s, now: t0 + 2) == 60)
        #expect(!policy.recordFailure(&s, now: t0 + 10))   // ignored during lockout
        #expect(policy.lockoutRemaining(s, now: t0 + 63) == 0)
        #expect(policy.attemptsLeft(s) == 3)               // fresh set of attempts afterwards
    }

    @Test func successResetsFailures() {
        var s = AppLockPolicy.AppState()
        policy.recordFailure(&s, now: t0)
        policy.recordFailure(&s, now: t0)
        policy.grant(&s, now: t0)
        #expect(policy.attemptsLeft(s) == 3)
    }

    @Test func onlyStrangersAndSpoofsCount() {
        #expect(FaceScan.Outcome.stranger.isIntrusion)
        #expect(FaceScan.Outcome.spoof.isIntrusion)
        #expect(!FaceScan.Outcome.noFace.isIntrusion)
        #expect(!FaceScan.Outcome.weakTurn.isIntrusion)
    }
}

@Suite struct ProtectedAppTests {
    @Test func entriesSavedBeforeStrictModeStillLoad() throws {
        let old = Data(#"[{"bundleID":"a.b","name":"A","path":"/Applications/A.app"}]"#.utf8)
        let apps = try JSONDecoder().decode([ProtectedApp].self, from: old)
        #expect(apps == [ProtectedApp(bundleID: "a.b", name: "A", path: "/Applications/A.app", fullCover: false)])
    }

    @Test func strictModeRoundTrips() throws {
        let app = ProtectedApp(bundleID: "a.b", name: "A", path: "/A.app", fullCover: true)
        #expect(try JSONDecoder().decode(ProtectedApp.self, from: JSONEncoder().encode(app)) == app)
    }
}

@Suite struct ShortcutTests {
    @Test func defaultsAreDistinctAndReadable() {
        #expect(ShortcutAction.lockCurrent.standard.display == "⌃⌥L")
        #expect(ShortcutAction.lockAll.standard.display == "⌃⌥⌘L")
        #expect(ShortcutAction.lockCurrent.standard != ShortcutAction.lockAll.standard)
    }

    @Test func needsAStrongModifier() {
        #expect(!Shortcut(keyCode: 37, modifiers: 0).isValid)          // bare L
        #expect(!Shortcut(keyCode: 37, modifiers: 512).isValid)        // ⇧L
        #expect(Shortcut(keyCode: 37, modifiers: 4096).isValid)        // ⌃L
        #expect(!Shortcut(keyCode: 999, modifiers: 4096).isValid)      // unknown key
    }
}
