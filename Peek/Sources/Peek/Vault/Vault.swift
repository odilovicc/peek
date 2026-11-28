// Encrypted store for the Mac password and enrolled faces.
//
// A P256 key in the Secure Enclave (Touch ID: biometryCurrentSet) protects a random 256-bit vault
// key via ECDH with an ephemeral key. Contents are AES-GCM sealed under the vault key. Touch ID
// opens a *session*: the vault key stays in memory until `sessionDuration` passes, so unlocking at
// the lock screen (where no Touch ID prompt can appear) still works. Validated in milestone 1.

import CryptoKit
import Foundation
import LocalAuthentication
import Observation

struct VaultContents: Codable, Equatable, Sendable {
    var password: Data?
    var identities: [FaceIdentity] = []
}

enum VaultError: LocalizedError, Equatable {
    case missing
    case alreadyExists
    case locked
    case corrupted(String)

    var errorDescription: String? {
        switch self {
        case .missing: return "Хранилище ещё не создано."
        case .alreadyExists: return "Хранилище уже существует."
        case .locked: return "Сессия закрыта — нужен Touch ID."
        case .corrupted(let d): return "Хранилище повреждено: \(d)"
        }
    }
}

// MARK: - Key protection (Secure Enclave in the app, software key in tests)

protocol KeyProtector: Sendable {
    /// Opaque persisted key material (an SE key blob, or raw bytes for the software key).
    var keyBlob: Data { get }
    var publicKey: P256.KeyAgreement.PublicKey { get }
    func sharedSecret(with publicKey: P256.KeyAgreement.PublicKey) throws -> SharedSecret
}

protocol KeyProtectorFactory: Sendable {
    func create() throws -> KeyProtector
    /// Authenticates the user (Touch ID for the SE key) and returns a protector able to unwrap.
    func open(keyBlob: Data, reason: String) async throws -> KeyProtector
}

struct SecureEnclaveKeyFactory: KeyProtectorFactory {
    struct Protector: KeyProtector, @unchecked Sendable {
        let key: SecureEnclave.P256.KeyAgreement.PrivateKey
        var keyBlob: Data { key.dataRepresentation }
        var publicKey: P256.KeyAgreement.PublicKey { key.publicKey }
        func sharedSecret(with publicKey: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
            try key.sharedSecretFromKeyAgreement(with: publicKey)
        }
    }

    private func accessControl() throws -> SecAccessControl {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error
        ) else { throw error!.takeRetainedValue() as Error }
        return access
    }

    func create() throws -> KeyProtector {
        Protector(key: try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: accessControl()))
    }

    func open(keyBlob: Data, reason: String) async throws -> KeyProtector {
        let context = LAContext()
        try await context.evaluateAccessControl(accessControl(), operation: .useKeyKeyExchange, localizedReason: reason)
        return Protector(key: try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: keyBlob, authenticationContext: context))
    }
}

/// Unprotected key for unit tests only.
struct SoftwareKeyFactory: KeyProtectorFactory {
    struct Protector: KeyProtector {
        let key: P256.KeyAgreement.PrivateKey
        var keyBlob: Data { key.rawRepresentation }
        var publicKey: P256.KeyAgreement.PublicKey { key.publicKey }
        func sharedSecret(with publicKey: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
            try key.sharedSecretFromKeyAgreement(with: publicKey)
        }
    }
    func create() throws -> KeyProtector { Protector(key: P256.KeyAgreement.PrivateKey()) }
    func open(keyBlob: Data, reason: String) async throws -> KeyProtector {
        Protector(key: try P256.KeyAgreement.PrivateKey(rawRepresentation: keyBlob))
    }
}

// MARK: - Vault

@MainActor
@Observable
final class Vault {
    enum State: Equatable {
        case missing
        case locked
        case unlocked(until: Date)
    }

    private struct File: Codable {
        var version = 1
        var keyBlob: Data
        var ephemeralPublicKey: Data
        var sealedVaultKey: Data
        var sealedContents: Data
    }

    nonisolated static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Peek", isDirectory: true)

    private(set) var state: State = .missing
    /// Decrypted contents — only while the session is open.
    private(set) var contents: VaultContents?
    var sessionDuration: TimeInterval = 8 * 3600

    private let fileURL: URL
    private let factory: KeyProtectorFactory
    private var vaultKey: SymmetricKey?
    private var expiryTask: Task<Void, Never>?

    init(directory: URL = Vault.defaultDirectory, factory: KeyProtectorFactory = SecureEnclaveKeyFactory()) {
        fileURL = directory.appendingPathComponent("vault.json")
        self.factory = factory
        state = FileManager.default.fileExists(atPath: fileURL.path) ? .locked : .missing
    }

    var isUnlocked: Bool {
        if case .unlocked(let until) = state { return until > Date() }
        return false
    }

    /// Creates an empty vault, then opens it with Touch ID — proving the gate works before anything is stored.
    func create(reason: String = "создать хранилище Peek") async throws {
        guard state == .missing else { throw VaultError.alreadyExists }
        let protector = try factory.create()
        let key = SymmetricKey(size: .bits256)
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let wrapKey = Self.derive(try ephemeral.sharedSecretFromKeyAgreement(with: protector.publicKey))
        let file = File(
            keyBlob: protector.keyBlob,
            ephemeralPublicKey: ephemeral.publicKey.rawRepresentation,
            sealedVaultKey: try Self.seal(key.withUnsafeBytes { Data($0) }, with: wrapKey),
            sealedContents: try Self.seal(JSONEncoder().encode(VaultContents()), with: key)
        )
        try write(file)
        state = .locked
        EventLog.log("vault", "created")
        try await unlock(reason: reason)
    }

    func unlock(reason: String = "открыть хранилище Peek") async throws {
        let file = try read()
        let protector = try await factory.open(keyBlob: file.keyBlob, reason: reason)
        do {
            let ephemeral = try P256.KeyAgreement.PublicKey(rawRepresentation: file.ephemeralPublicKey)
            let wrapKey = Self.derive(try protector.sharedSecret(with: ephemeral))
            let key = SymmetricKey(data: try Self.open(file.sealedVaultKey, with: wrapKey))
            let decoded = try JSONDecoder().decode(VaultContents.self, from: Self.open(file.sealedContents, with: key))
            vaultKey = key
            contents = decoded
        } catch {
            throw VaultError.corrupted(error.localizedDescription)
        }
        let until = Date().addingTimeInterval(sessionDuration)
        state = .unlocked(until: until)
        EventLog.log("vault", "session opened (Touch ID) until \(until.formatted(date: .omitted, time: .shortened))")
        scheduleExpiry(at: until)
    }

    func lock() {
        if vaultKey != nil { EventLog.log("vault", "session closed") }
        expiryTask?.cancel()
        vaultKey = nil
        contents = nil
        if state != .missing { state = .locked }
    }

    /// Mutates and re-seals the contents. Requires an open session.
    func update(_ mutate: (inout VaultContents) -> Void) throws {
        guard isUnlocked, let key = vaultKey, var current = contents else { throw VaultError.locked }
        mutate(&current)
        var file = try read()
        file.sealedContents = try Self.seal(JSONEncoder().encode(current), with: key)
        try write(file)
        contents = current
    }

    /// Deletes the vault file and forgets the session. Irreversible.
    func reset() throws {
        lock()
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        state = .missing
    }

    // MARK: Internals

    private func scheduleExpiry(at date: Date) {
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(date.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled else { return }
            self?.lock()
        }
    }

    private func read() throws -> File {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { throw VaultError.missing }
        do { return try JSONDecoder().decode(File.self, from: Data(contentsOf: fileURL)) }
        catch { throw VaultError.corrupted(error.localizedDescription) }
    }

    private func write(_ file: File) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(file).write(to: fileURL, options: [.atomic, .completeFileProtection])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func derive(_ secret: SharedSecret) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("peek.vault.v1".utf8), sharedInfo: Data(), outputByteCount: 32)
    }

    private static func seal(_ data: Data, with key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: key).combined else { throw VaultError.corrupted("seal") }
        return combined
    }

    private static func open(_ data: Data, with key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }
}
