// Embedding math, enrolled identities and matching.
// FaceEmbedding math and the dual centroid/max-sample match rule are adapted from Glance (MIT).

import CoreGraphics
import Foundation

protocol FaceEmbedder: Sendable {
    var name: String { get }
    /// Stored with every identity so embeddings from different models are never compared.
    var modelIdentifier: String { get }
    var embeddingDimension: Int { get }
    var requiresAlignment: Bool { get }
    func embedding(for face: CGImage) throws -> [Float]
}

enum FaceEmbedding {
    static func l2Normalized(_ vector: [Float]) -> [Float] {
        let norm = sqrt(vector.reduce(Float(0)) { $0 + $1 * $1 })
        guard norm > 0 else { return vector }
        return vector.map { $0 / norm }
    }

    /// Cosine similarity, -1...1.
    static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, normA: Float = 0, normB: Float = 0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        guard normA > 0, normB > 0 else { return 0 }
        return dot / (normA.squareRoot() * normB.squareRoot())
    }

    /// Normalize each vector, average, renormalize — so no single sample dominates by magnitude.
    static func average(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first, !first.isEmpty else { return nil }
        let valid = vectors.filter { $0.count == first.count }
        var sum = [Float](repeating: 0, count: first.count)
        for vector in valid {
            let normalized = l2Normalized(vector)
            for i in 0..<normalized.count { sum[i] += normalized[i] }
        }
        return l2Normalized(sum.map { $0 / Float(valid.count) })
    }
}

struct FaceSample: Codable, Equatable, Sendable {
    var embedding: [Float]
    /// Enrollment pose name ("center", "left", …) or "debug" for quick captures.
    var pose: String
    var quality: Float?
    var capturedAt: Date
}

struct FaceIdentity: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var samples: [FaceSample]
    var modelIdentifier: String
    var isEnabled = true

    var template: [Float]? { FaceEmbedding.average(samples.map(\.embedding)) }
}

struct FaceMatch: Equatable, Sendable {
    let identityID: UUID
    let name: String
    /// Similarity to the identity's averaged template.
    let centroidSimilarity: Float
    /// Similarity to its closest single sample — catches poses the average blurs away.
    let maxSampleSimilarity: Float
    let isMatch: Bool
}

enum FaceMatcher {
    /// Glance's default unlock threshold, tuned for ArcFace w600k_mbf.
    static let defaultThreshold: Float = 0.66

    /// Best-scoring enabled identity from the same model. `isMatch` requires BOTH the centroid and
    /// the closest sample to clear the threshold.
    static func bestMatch(
        for embedding: [Float],
        in identities: [FaceIdentity],
        modelIdentifier: String,
        threshold: Float = defaultThreshold
    ) -> FaceMatch? {
        identities
            .filter { $0.isEnabled && $0.modelIdentifier == modelIdentifier && !$0.samples.isEmpty }
            .compactMap { identity -> FaceMatch? in
                guard let template = identity.template else { return nil }
                let centroid = FaceEmbedding.cosineSimilarity(embedding, template)
                let maxSample = identity.samples.map { FaceEmbedding.cosineSimilarity(embedding, $0.embedding) }.max() ?? centroid
                return FaceMatch(identityID: identity.id, name: identity.name,
                                 centroidSimilarity: centroid, maxSampleSimilarity: maxSample,
                                 isMatch: centroid >= threshold && maxSample >= threshold)
            }
            .max { $0.centroidSimilarity < $1.centroidSimilarity }
    }
}
