import Foundation
import Testing
@testable import Peek

@Suite struct EnrollmentSessionTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func frame(yaw: Float, pitch: Float, width: Float = 0.3) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.faceCount = 1
        a.widthFraction = width
        a.quality = 0.5
        a.yaw = yaw
        a.pitch = pitch
        a.embedding = [1, 0, 0]
        return a
    }

    /// Head angles (absolute) that satisfy each pose for a user whose neutral pitch is `neutralPitch`.
    private func angles(for pose: EnrollmentPose, neutralPitch: Float) -> (Float, Float) {
        let yaw: Float = switch pose.yawBand { case .left: 0.35; case .right: -0.35; case .none: 0 }
        let dp: Float = switch pose.pitchBand { case .up: -0.25; case .down: 0.25; case .none: 0 }
        return (yaw, neutralPitch + dp)
    }

    /// Feeds frames at 10 fps until the pose changes or `limit` seconds pass. Returns the new time.
    @discardableResult
    private func hold(_ s: inout EnrollmentSession, yaw: Float, pitch: Float, from t: Date, limit: TimeInterval = 5) -> Date {
        var now = t
        let start = s.poseIndex
        while now.timeIntervalSince(t) < limit, s.poseIndex == start, !s.isComplete {
            s.feed(frame(yaw: yaw, pitch: pitch), now: now)
            now = now.addingTimeInterval(0.1)
        }
        return now
    }

    @Test func completesAllPosesWithCameraAboveScreen() {
        // Neutral pitch +0.15 (real value measured on this MacBook): Glance's absolute
        // ±0.15 center band would never accept it; the baseline makes every pose reachable.
        var s = EnrollmentSession(now: t0)
        var now = t0
        for pose in EnrollmentPose.allCases {
            #expect(s.currentPose == pose)
            let (yaw, pitch) = angles(for: pose, neutralPitch: 0.15)
            now = hold(&s, yaw: yaw, pitch: pitch, from: now)
        }
        #expect(s.isComplete)
        #expect(s.feedback == .complete)
        #expect(s.samples.count == 18)
        #expect(Set(s.samples.map(\.pose)).count == 9)
        #expect(abs(s.baseline.pitch - 0.15) < 0.001)
    }

    @Test func nothingIsCapturedDuringInitialDelay() {
        var s = EnrollmentSession(now: t0)
        hold(&s, yaw: 0, pitch: 0, from: t0, limit: 1.4)
        #expect(s.samples.isEmpty)
    }

    @Test func breakingTheHoldResetsProgress() {
        var s = EnrollmentSession(now: t0)
        var now = t0.addingTimeInterval(2)
        for _ in 0..<5 {           // 0.4 s of valid frames — shorter than the 0.5 s hold
            s.feed(frame(yaw: 0, pitch: 0), now: now); now += 0.1
        }
        s.feed(frame(yaw: 0.4, pitch: 0), now: now); now += 0.1   // looked away
        for _ in 0..<5 {
            s.feed(frame(yaw: 0, pitch: 0), now: now); now += 0.1
        }
        #expect(s.samples.isEmpty)
    }

    @Test func issuesAreReportedNotSwallowed() {
        var s = EnrollmentSession(now: t0)
        var a = FrameAnalysis()
        a.issue = .visionError("ANE broke")
        s.feed(a, now: t0)
        #expect(s.feedback == .problem("Ошибка Vision: ANE broke"))

        s.feed(frame(yaw: 0, pitch: 0, width: 0.1), now: t0)
        #expect(s.feedback == .tooFar)

        var none = FrameAnalysis()
        none.issue = .noFace
        s.feed(none, now: t0)
        #expect(s.feedback == .waitingForFace)
    }

    @Test func extremeTurnIsRejected() {
        var s = EnrollmentSession(now: t0)
        s.feed(frame(yaw: 0.6, pitch: 0), now: t0.addingTimeInterval(3))
        #expect(s.feedback == .tooMuch("Слишком сильно влево"))
    }

    @Test func headTurnPointsTowardMovement() throws {
        var s = EnrollmentSession(now: t0)
        hold(&s, yaw: 0, pitch: 0, from: t0)              // finish center
        #expect(s.currentPose == .left)
        s.feed(frame(yaw: 0.2, pitch: 0), now: t0.addingTimeInterval(10))   // turning left
        let turn = try #require(s.headTurn)
        #expect(abs(turn.angle - 270) < 1)
        s.feed(frame(yaw: 0, pitch: -0.15), now: t0.addingTimeInterval(10.1)) // looking up
        #expect(abs(try #require(s.headTurn).angle - 0) < 1)
    }

    @Test func stalledPoseWidensBand() {
        var s = EnrollmentSession(now: t0)
        var now = hold(&s, yaw: 0, pitch: 0, from: t0)     // center done
        // 0.21 rad is just short of the 0.24 left threshold…
        now = hold(&s, yaw: 0.21, pitch: 0, from: now, limit: 11)
        #expect(s.currentPose == .left)
        // …but after the 12 s stall timeout the band widens (0.24 / 1.25 = 0.19).
        hold(&s, yaw: 0.21, pitch: 0, from: now, limit: 5)
        #expect(s.currentPose == .topLeft)
    }
}
