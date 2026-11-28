// Guided 9-pose face enrollment as a pure state machine: feed it frame analyses + a clock, read
// back the current pose, feedback text, ring state and collected samples. No camera, no UI, so it
// is fully unit-testable.
//
// Pose bands, hold/streak debouncing and the stall widening are adapted from Glance (MIT).
// Peek's change: the center pose is captured with a lenient pitch band and its average yaw/pitch
// becomes the BASELINE for all other poses. A MacBook camera sits above the screen, so "looking
// straight" already reads as pitch ≈ +0.1…+0.2; without a baseline the up/down poses are skewed.

import Foundation

enum EnrollmentPose: Int, CaseIterable, Sendable {
    case center, left, topLeft, top, topRight, right, bottomRight, bottom, bottomLeft

    enum YawBand { case left, none, right }
    enum PitchBand { case up, none, down }

    var yawBand: YawBand {
        switch self {
        case .left, .topLeft, .bottomLeft: return .left
        case .right, .topRight, .bottomRight: return .right
        case .center, .top, .bottom: return .none
        }
    }

    var pitchBand: PitchBand {
        switch self {
        case .top, .topLeft, .topRight: return .up
        case .bottom, .bottomLeft, .bottomRight: return .down
        case .center, .left, .right: return .none
        }
    }

    /// Ring position (0 = up, clockwise) as seen in the mirrored preview; nil for center.
    var compassAngle: Double? {
        switch self {
        case .center: return nil
        case .top: return 0
        case .topRight: return 45
        case .right: return 90
        case .bottomRight: return 135
        case .bottom: return 180
        case .bottomLeft: return 225
        case .left: return 270
        case .topLeft: return 315
        }
    }

    var instruction: String {
        switch self {
        case .center: return "Смотри прямо в камеру"
        case .left: return "Поверни голову влево"
        case .topLeft: return "Голову влево и вверх"
        case .top: return "Подними голову"
        case .topRight: return "Голову вправо и вверх"
        case .right: return "Поверни голову вправо"
        case .bottomRight: return "Голову вправо и вниз"
        case .bottom: return "Опусти голову"
        case .bottomLeft: return "Голову влево и вниз"
        }
    }

    /// >1 relaxes the bands; looking down is physically harder to hold.
    var leniency: Float {
        switch self {
        case .bottomLeft, .bottomRight: return 1.5
        case .bottom: return 1.2
        default: return 1
        }
    }

    var name: String {
        switch self {
        case .center: return "center"
        case .left: return "left"
        case .topLeft: return "top_left"
        case .top: return "top"
        case .topRight: return "top_right"
        case .right: return "right"
        case .bottomRight: return "bottom_right"
        case .bottom: return "bottom"
        case .bottomLeft: return "bottom_left"
        }
    }
}

struct EnrollmentSession {
    struct Config {
        var samplesPerPose = 2
        var requiredStreak = 3
        var holdDuration: TimeInterval = 0.5
        var initialDelay: TimeInterval = 1.5
        var minimumFaceWidth: Float = 0.2
        // Radians. Vision: +yaw = head turned left, +pitch = looking down.
        var yawInner: Float = 0.24
        var yawCenterTolerance: Float = 0.18
        var yawOuterCap: Float = 0.51
        var pitchInner: Float = 0.17
        var pitchCenterTolerance: Float = 0.15
        /// Absolute pitch tolerance for the first (baseline) center capture — the camera is above the screen.
        var baselinePitchTolerance: Float = 0.25
        var pitchOuterCap: Float = 0.37
        var stallTimeout: TimeInterval = 12
        var stallWidenFactor: Float = 1.25
    }

    enum Feedback: Equatable {
        case waitingForFace
        case tooFar
        case problem(String)
        case tooMuch(String)
        case turn(EnrollmentPose)
        case holdStill
        case complete

        var message: String {
            switch self {
            case .waitingForFace: return "Ищу лицо…"
            case .tooFar: return "Подвинься ближе"
            case .problem(let text): return text
            case .tooMuch(let text): return text
            case .turn(let pose): return pose.instruction
            case .holdStill: return "Замри…"
            case .complete: return "Лицо отсканировано"
            }
        }
    }

    enum Event: Equatable {
        case captured(EnrollmentPose)
        case poseCompleted(EnrollmentPose)
        case completed
    }

    struct HeadTurn: Equatable {
        /// Compass angle, same frame as `EnrollmentPose.compassAngle`.
        let angle: Double
        /// 0…1 toward the current pose's threshold.
        let progress: Double
    }

    let config: Config
    private(set) var poseIndex = 0
    private(set) var capturedForPose = 0
    private(set) var capturedPoses: Set<EnrollmentPose> = []
    private(set) var samples: [FaceSample] = []
    private(set) var feedback: Feedback = .waitingForFace
    private(set) var baseline: (yaw: Float, pitch: Float) = (0, 0)
    /// Yaw/pitch relative to the baseline for the latest frame with a face.
    private(set) var relative: (yaw: Float, pitch: Float)?

    private var streak = 0
    private var holdStartedAt: Date?
    private var poseStartedAt: Date
    private let readyAt: Date
    private var centerReadings: [(Float, Float)] = []

    init(config: Config = Config(), now: Date = Date()) {
        self.config = config
        poseStartedAt = now
        readyAt = now.addingTimeInterval(config.initialDelay)
    }

    var currentPose: EnrollmentPose? { EnrollmentPose(rawValue: poseIndex) }
    var isComplete: Bool { currentPose == nil }

    var progress: Double {
        let total = Double(EnrollmentPose.allCases.count * config.samplesPerPose)
        return min(Double(poseIndex * config.samplesPerPose + capturedForPose) / total, 1)
    }

    var headTurn: HeadTurn? {
        guard let pose = currentPose, pose != .center, let relative else { return nil }
        let x = Double(-relative.yaw / (config.yawInner / pose.leniency))
        let y = Double(-relative.pitch / (config.pitchInner / pose.leniency))
        let magnitude = (x * x + y * y).squareRoot()
        guard magnitude > 0.15 else { return nil }
        let degrees = atan2(x, y) * 180 / .pi
        return HeadTurn(angle: degrees < 0 ? degrees + 360 : degrees, progress: min(magnitude, 1))
    }

    @discardableResult
    mutating func feed(_ analysis: FrameAnalysis, now: Date = Date()) -> Event? {
        guard let pose = currentPose else { return nil }

        if let issue = analysis.issue {
            switch issue {
            case .noFace: feedback = .waitingForFace
            case .tooFar: feedback = .tooFar
            default: feedback = .problem(issue.message)
            }
            return interrupt()
        }
        guard let yaw = analysis.yaw, let pitch = analysis.pitch, let embedding = analysis.embedding else {
            feedback = .waitingForFace
            return interrupt()
        }
        if let width = analysis.widthFraction, width < config.minimumFaceWidth {
            feedback = .tooFar
            return interrupt()
        }

        let rel = (yaw: yaw - baseline.yaw, pitch: pitch - baseline.pitch)
        relative = rel
        if let overshoot = overshootMessage(rel) {
            feedback = .tooMuch(overshoot)
            return interrupt()
        }

        let widened = now.timeIntervalSince(poseStartedAt) > config.stallTimeout
        guard now >= readyAt, matches(pose: pose, yaw: yaw, pitch: pitch, rel: rel, widened: widened) else {
            feedback = .turn(pose)
            return interrupt()
        }

        feedback = .holdStill
        if holdStartedAt == nil { holdStartedAt = now }
        guard now.timeIntervalSince(holdStartedAt!) >= config.holdDuration else { return nil }
        streak += 1
        guard streak >= config.requiredStreak else { return nil }
        streak = 0

        samples.append(FaceSample(embedding: embedding, pose: pose.name, quality: analysis.quality, capturedAt: now))
        if pose == .center { centerReadings.append((yaw, pitch)) }
        capturedForPose += 1
        guard capturedForPose >= config.samplesPerPose else { return .captured(pose) }

        if pose == .center {
            let n = Float(centerReadings.count)
            baseline = (centerReadings.map(\.0).reduce(0, +) / n, centerReadings.map(\.1).reduce(0, +) / n)
        }
        capturedPoses.insert(pose)
        poseIndex += 1
        capturedForPose = 0
        poseStartedAt = now
        holdStartedAt = nil
        if let next = currentPose {
            feedback = .turn(next)
            return .poseCompleted(pose)
        }
        feedback = .complete
        return .completed
    }

    private mutating func interrupt() -> Event? {
        streak = 0
        holdStartedAt = nil
        return nil
    }

    private func matches(pose: EnrollmentPose, yaw: Float, pitch: Float,
                         rel: (yaw: Float, pitch: Float), widened: Bool) -> Bool {
        let factor = (widened ? config.stallWidenFactor : 1) * pose.leniency
        if pose == .center {
            // Baseline capture: absolute values, lenient pitch.
            return abs(yaw) < config.yawCenterTolerance * factor
                && abs(pitch) < config.baselinePitchTolerance * factor
        }
        let yawOK: Bool
        switch pose.yawBand {
        case .none: yawOK = abs(rel.yaw) < config.yawCenterTolerance * factor
        case .left: yawOK = rel.yaw > config.yawInner / factor
        case .right: yawOK = rel.yaw < -config.yawInner / factor
        }
        let pitchOK: Bool
        switch pose.pitchBand {
        case .none: pitchOK = abs(rel.pitch) < config.pitchCenterTolerance * factor
        case .up: pitchOK = rel.pitch < -config.pitchInner / factor
        case .down: pitchOK = rel.pitch > config.pitchInner / factor
        }
        return yawOK && pitchOK
    }

    /// Extreme turns give poor, unrepeatable embeddings — reject them with a direction hint.
    private func overshootMessage(_ rel: (yaw: Float, pitch: Float)) -> String? {
        let yawOver = abs(rel.yaw) / config.yawOuterCap
        let pitchOver = abs(rel.pitch) / config.pitchOuterCap
        guard max(yawOver, pitchOver) >= 1 else { return nil }
        let side = rel.yaw > 0 ? "влево" : "вправо"
        let vertical = rel.pitch < 0 ? "вверх" : "вниз"
        if yawOver >= 1, pitchOver >= 1 { return "Слишком сильно \(side) и \(vertical)" }
        return yawOver >= pitchOver ? "Слишком сильно \(side)" : "Слишком сильно \(vertical)"
    }
}
