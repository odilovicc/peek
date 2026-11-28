import Foundation
import Testing
@testable import Peek

@Suite struct FaceEmbeddingTests {
    @Test func cosineBasics() {
        #expect(FaceEmbedding.cosineSimilarity([1, 0], [1, 0]) == 1)
        #expect(FaceEmbedding.cosineSimilarity([1, 0], [0, 1]) == 0)
        #expect(FaceEmbedding.cosineSimilarity([1, 0], [-1, 0]) == -1)
        #expect(FaceEmbedding.cosineSimilarity([1, 0], [1, 0, 0]) == 0)  // dimension mismatch
        #expect(FaceEmbedding.cosineSimilarity([], []) == 0)
    }

    @Test func averageIgnoresMagnitude() throws {
        let avg = try #require(FaceEmbedding.average([[10, 0], [0, 1]]))
        #expect(abs(avg[0] - avg[1]) < 1e-6)  // both directions weigh equally
        #expect(abs(avg[0] * avg[0] + avg[1] * avg[1] - 1) < 1e-5)  // unit length
    }
}

@Suite struct FaceMatcherTests {
    private func identity(_ name: String, _ vectors: [[Float]], model: String = "m", enabled: Bool = true) -> FaceIdentity {
        FaceIdentity(name: name, samples: vectors.map { FaceSample(embedding: $0, pose: "c", quality: nil, capturedAt: Date()) },
                     modelIdentifier: model, isEnabled: enabled)
    }

    @Test func picksClosestIdentity() throws {
        let me = identity("me", [[1, 0, 0], [0.9, 0.1, 0]])
        let other = identity("other", [[0, 1, 0]])
        let m = try #require(FaceMatcher.bestMatch(for: [1, 0.05, 0], in: [other, me], modelIdentifier: "m"))
        #expect(m.name == "me")
        #expect(m.isMatch)
    }

    @Test func belowThresholdIsNotAMatch() throws {
        let me = identity("me", [[1, 0, 0]])
        let m = try #require(FaceMatcher.bestMatch(for: [0.5, 1, 0], in: [me], modelIdentifier: "m"))
        #expect(!m.isMatch)
    }

    @Test func requiresBothCentroidAndClosestSample() throws {
        // Centroid of two opposite-ish samples sits between them; the probe matches neither sample well.
        let me = identity("me", [[1, 0.0, 0], [0, 1, 0]])
        let m = try #require(FaceMatcher.bestMatch(for: [0.7, 0.7, 0], in: [me], modelIdentifier: "m", threshold: 0.8))
        #expect(m.centroidSimilarity > 0.8)
        #expect(m.maxSampleSimilarity < 0.8)
        #expect(!m.isMatch)
    }

    @Test func skipsDisabledAndOtherModels() {
        let disabled = identity("off", [[1, 0]], enabled: false)
        let otherModel = identity("old", [[1, 0]], model: "vision-v1")
        #expect(FaceMatcher.bestMatch(for: [1, 0], in: [disabled, otherModel], modelIdentifier: "m") == nil)
    }
}
