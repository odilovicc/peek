import Foundation
import Testing
@testable import Peek

@MainActor
@Suite struct VaultTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("peek-tests-\(UUID().uuidString)")

    private func makeVault() -> Vault { Vault(directory: dir, factory: SoftwareKeyFactory()) }

    @Test func createOpensSession() async throws {
        let vault = makeVault()
        #expect(vault.state == .missing)
        try await vault.create()
        #expect(vault.isUnlocked)
        #expect(vault.contents == VaultContents())
    }

    @Test func contentsSurviveRelaunch() async throws {
        let vault = makeVault()
        try await vault.create()
        let identity = FaceIdentity(name: "Я", samples: [FaceSample(embedding: [1, 0, 0], pose: "center", quality: 0.5, capturedAt: Date())],
                                    modelIdentifier: "m")
        try vault.update {
            $0.password = Data("hunter2".utf8)
            $0.identities = [identity]
        }

        let reopened = makeVault()   // fresh process: only the file on disk
        #expect(reopened.state == .locked)
        #expect(reopened.contents == nil)
        try await reopened.unlock()
        #expect(reopened.contents?.password == Data("hunter2".utf8))
        #expect(reopened.contents?.identities == [identity])
    }

    @Test func updateRequiresSession() async throws {
        let vault = makeVault()
        try await vault.create()
        vault.lock()
        #expect(vault.contents == nil)
        #expect(throws: VaultError.locked) { try vault.update { $0.password = Data("x".utf8) } }
    }

    @Test func fileDoesNotContainPlaintext() async throws {
        let vault = makeVault()
        try await vault.create()
        try vault.update { $0.password = Data("super-secret-password".utf8) }
        let raw = try Data(contentsOf: dir.appendingPathComponent("vault.json"))
        #expect(raw.range(of: Data("super-secret-password".utf8)) == nil)
    }

    @Test func tamperedFileIsRejected() async throws {
        let vault = makeVault()
        try await vault.create()
        let url = dir.appendingPathComponent("vault.json")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var sealed = Data(base64Encoded: json["sealedContents"] as! String)!
        sealed[sealed.count - 1] ^= 0xFF
        json["sealedContents"] = sealed.base64EncodedString()
        try JSONSerialization.data(withJSONObject: json).write(to: url)

        let reopened = makeVault()
        await #expect(throws: VaultError.self) { try await reopened.unlock() }
        #expect(!reopened.isUnlocked)
    }

    @Test func sessionExpires() async throws {
        let vault = makeVault()
        vault.sessionDuration = 0.2
        try await vault.create()
        #expect(vault.isUnlocked)
        try await Task.sleep(for: .milliseconds(400))
        #expect(!vault.isUnlocked)
        #expect(vault.contents == nil)
    }

    @Test func resetDeletesEverything() async throws {
        let vault = makeVault()
        try await vault.create()
        try vault.reset()
        #expect(vault.state == .missing)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("vault.json").path))
    }
}
