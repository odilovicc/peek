// Small secrets that must be readable without Touch ID (alerts work while the Peek session is
// closed): the Telegram bot token and the key of the attempts journal.
//
// NOT the login Keychain: a self-signed app has no Team ID, so its items are bound to the exact
// build hash and macOS asks for the password after every update, blocking launch. Instead the
// files are sealed under a key wrapped by a Secure Enclave key — useless if copied to another
// Mac, but any process already running as this user could use it.

import CryptoKit
import Foundation

struct SecretStore {
    private let directory: URL
    private let key: SymmetricKey

    init(directory: URL, key: SymmetricKey) {
        self.directory = directory
        self.key = key
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
    }

    private func url(_ name: String) -> URL { directory.appendingPathComponent("\(name).enc") }

    func data(_ name: String) -> Data? {
        guard let sealed = try? Data(contentsOf: url(name)), let box = try? AES.GCM.SealedBox(combined: sealed) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    func set(_ data: Data?, for name: String) {
        guard let data else {
            try? FileManager.default.removeItem(at: url(name))
            return
        }
        guard let sealed = try? AES.GCM.seal(data, using: key).combined else { return }
        try? sealed.write(to: url(name), options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(name).path)
    }

    // MARK: Device key (Secure Enclave, no user prompt)

    private struct Wrapped: Codable {
        let enclaveKey: Data
        let ephemeralPublicKey: Data
        let sealedKey: Data
    }

    /// Loads the store's key, creating it on first use. Nil if the Secure Enclave refuses.
    static func openDefault(in directory: URL = Vault.defaultDirectory.appendingPathComponent("secrets", isDirectory: true)) -> SecretStore? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("device.key")
        func derive(_ secret: SharedSecret) -> SymmetricKey {
            secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("peek.secrets.v1".utf8), sharedInfo: Data(), outputByteCount: 32)
        }
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                let wrapped = try JSONDecoder().decode(Wrapped.self, from: Data(contentsOf: file))
                let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: wrapped.enclaveKey)
                let ephemeral = try P256.KeyAgreement.PublicKey(rawRepresentation: wrapped.ephemeralPublicKey)
                let wrapping = derive(try enclave.sharedSecretFromKeyAgreement(with: ephemeral))
                let raw = try AES.GCM.open(AES.GCM.SealedBox(combined: wrapped.sealedKey), using: wrapping)
                return SecretStore(directory: directory, key: SymmetricKey(data: raw))
            }
            let enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey()
            let ephemeral = P256.KeyAgreement.PrivateKey()
            let wrapping = derive(try ephemeral.sharedSecretFromKeyAgreement(with: enclave.publicKey))
            let key = SymmetricKey(size: .bits256)
            let wrapped = Wrapped(enclaveKey: enclave.dataRepresentation,
                                  ephemeralPublicKey: ephemeral.publicKey.rawRepresentation,
                                  sealedKey: try AES.GCM.seal(key.withUnsafeBytes { Data($0) }, using: wrapping).combined!)
            try JSONEncoder().encode(wrapped).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return SecretStore(directory: directory, key: key)
        } catch {
            EventLog.log("alert", "secret store unavailable: \(error.localizedDescription)")
            return nil
        }
    }
}
