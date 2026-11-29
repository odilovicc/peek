// One frame in → everything we know about the face out, including the exact reason a frame is
// unusable. Nothing is swallowed: a Vision or model error becomes `.visionError` / `.embedError`,
// never a silent "no face".

import CoreGraphics
import Foundation

enum FaceIssue: Equatable, Sendable {
    case visionError(String)
    case noFace
    case tooFar(width: Float)
    case lowQuality(Float)
    case noLandmarks
    case embedError(String)

    var message: String {
        switch self {
        case .visionError(let e): return "Ошибка Vision: \(e)"
        case .noFace: return "Лицо не найдено"
        case .tooFar(let w): return String(format: "Подойди ближе (лицо %.0f%% кадра)", w * 100)
        case .lowQuality(let q): return String(format: "Плохое качество кадра (%.2f) — больше света?", q)
        case .noLandmarks: return "Не видно глаз, носа или рта"
        case .embedError(let e): return "Ошибка модели: \(e)"
        }
    }
}

struct FrameAnalysis: @unchecked Sendable {
    var faceCount = 0
    var face: DetectedFace?
    var widthFraction: Float?
    var quality: Float?
    var yaw: Float?
    var pitch: Float?
    var alignmentTier: AlignmentTier?
    var alignedImage: CGImage?
    var embedding: [Float]?
    var detectMs = 0.0
    var embedMs = 0.0
    var issue: FaceIssue?
    /// Liveness measurements for this frame — only filled for subscribers that asked for them.
    var liveness: LivenessFrame?
    /// The camera frame this came from — kept for the intruder photo.
    var frame: CameraFrame?

    /// True when the frame produced a trustworthy embedding.
    var isUsable: Bool { issue == nil && embedding != nil }
}

struct FaceAnalyzer: Sendable {
    struct Limits: Sendable {
        /// Below this fraction of the frame width the face is too far (Glance: 0.18 unlock / 0.20 enroll).
        var minimumFaceWidth: Float = 0.18
        var qualityFloor: Float = 0.2
    }

    let embedder: FaceEmbedder
    var limits = Limits()

    /// Synchronous and CPU-heavy — call from a background task.
    func analyze(_ image: CGImage) -> FrameAnalysis {
        var result = FrameAnalysis()
        let t0 = Date()
        let faces: [DetectedFace]
        do {
            faces = try FaceDetector.detectFaces(in: image)
        } catch {
            result.issue = .visionError(error.localizedDescription)
            return result
        }
        result.detectMs = Date().timeIntervalSince(t0) * 1000
        result.faceCount = faces.count

        guard let face = faces.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) else {
            result.issue = .noFace
            return result
        }
        result.face = face
        let width = Float(face.normalizedBoundingBox.width)
        result.widthFraction = width
        result.quality = face.quality
        result.yaw = face.yaw
        result.pitch = face.pitch

        if width < limits.minimumFaceWidth {
            result.issue = .tooFar(width: width)
            return result
        }
        if let q = face.quality, q < limits.qualityFloor {
            result.issue = .lowQuality(q)
            return result
        }

        // Only a 5-point alignment is canonical enough for ArcFace; looser tiers are rejected.
        let aligned = FaceAligner.align(face, from: image)
        guard let aligned, aligned.tier == .fivePoint else {
            result.alignmentTier = aligned?.tier
            result.issue = .noLandmarks
            return result
        }
        result.alignmentTier = aligned.tier
        result.alignedImage = aligned.image

        let t1 = Date()
        do {
            result.embedding = try embedder.embedding(for: aligned.image)
        } catch {
            result.issue = .embedError(error.localizedDescription)
        }
        result.embedMs = Date().timeIntervalSince(t1) * 1000
        return result
    }
}
