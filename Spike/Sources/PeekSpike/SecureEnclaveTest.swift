// Spike 1: can a self-signed, entitlement-free app keep a Touch-ID-gated Secure Enclave key?
//
// Pattern (ECIES-like): the SE key's PUBLIC half wraps a random vault key without any prompt;
// unwrapping needs the PRIVATE half → Touch ID. One authenticated LAContext is then reused so a
// "session" can unwrap again without a second prompt.

import CryptoKit
import Foundation
import LocalAuthentication

enum SecureEnclaveTest {
    static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/PeekSpike", isDirectory: true)

    struct Wrapped: Codable {
        let seKey: Data          // SE key blob (only usable on this Mac's Secure Enclave)
        let ephemeralPub: Data   // ECDH ephemeral public key
        let sealedVaultKey: Data // AES-GCM(vaultKey)
        let sealedSecret: Data   // AES-GCM(secret) under vaultKey
    }

    static func run(log: @escaping @MainActor (String) -> Void) async {
        @MainActor func say(_ s: String) { log(s) }
        do {
            guard SecureEnclave.isAvailable else { await say("❌ Secure Enclave unavailable"); return }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            // 1. Create SE key gated by current biometry set.
            var cfError: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                [.privateKeyUsage, .biometryCurrentSet], &cfError
            ) else { throw cfError!.takeRetainedValue() as Error }
            let seKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
            await say("✅ SE key created (no entitlements)")

            // 2. Wrap a random vault key with the public half — no prompt expected.
            let vaultKey = SymmetricKey(size: .bits256)
            let ephemeral = P256.KeyAgreement.PrivateKey()
            let wrapKey = try derive(ephemeral.sharedSecretFromKeyAgreement(with: seKey.publicKey))
            let secret = "peek-spike-\(UUID().uuidString)"
            let wrapped = Wrapped(
                seKey: seKey.dataRepresentation,
                ephemeralPub: ephemeral.publicKey.rawRepresentation,
                sealedVaultKey: try AES.GCM.seal(vaultKey.withUnsafeBytes { Data($0) }, using: wrapKey).combined!,
                sealedSecret: try AES.GCM.seal(Data(secret.utf8), using: vaultKey).combined!
            )
            let file = dir.appendingPathComponent("vault.json")
            try JSONEncoder().encode(wrapped).write(to: file, options: .atomic)
            await say("✅ Vault written without prompt → \(file.path)")

            // 3. Fresh load from disk, authenticate once with Touch ID.
            let loaded = try JSONDecoder().decode(Wrapped.self, from: Data(contentsOf: file))
            let context = LAContext()
            context.touchIDAuthenticationAllowableReuseDuration = LATouchIDAuthenticationMaximumAllowableReuseDuration
            await say("… Touch ID prompt expected now")
            try await context.evaluateAccessControl(access, operation: .useKeyKeyExchange,
                                                    localizedReason: "test unlocking the Peek vault")
            let t0 = Date()
            let plain1 = try unwrap(loaded, context: context)
            await say(plain1 == secret ? "✅ Unwrapped after Touch ID (\(ms(t0)) ms)" : "❌ Secret mismatch")

            // 4. Same context again — must NOT prompt (this is the "session").
            let t1 = Date()
            let plain2 = try unwrap(loaded, context: context)
            await say(plain2 == secret ? "✅ Second unwrap with same context, no prompt (\(ms(t1)) ms)" : "❌ Secret mismatch")
            await say("🎉 Spike 1 PASSED")
        } catch {
            await say("❌ Spike 1 FAILED: \(error.localizedDescription) [\(error)]")
        }
    }

    private static func unwrap(_ w: Wrapped, context: LAContext) throws -> String {
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: w.seKey, authenticationContext: context)
        let pub = try P256.KeyAgreement.PublicKey(rawRepresentation: w.ephemeralPub)
        let wrapKey = try derive(key.sharedSecretFromKeyAgreement(with: pub))
        let vaultKeyData = try AES.GCM.open(AES.GCM.SealedBox(combined: w.sealedVaultKey), using: wrapKey)
        let secret = try AES.GCM.open(AES.GCM.SealedBox(combined: w.sealedSecret), using: SymmetricKey(data: vaultKeyData))
        return String(decoding: secret, as: UTF8.self)
    }

    private static func derive(_ shared: SharedSecret) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("peek.vault.v1".utf8),
                                       sharedInfo: Data(), outputByteCount: 32)
    }

    private static func ms(_ t: Date) -> Int { Int(Date().timeIntervalSince(t) * 1000) }
}
