// Failed attempts by someone else (stranger or fake), with a photo. AES-GCM encrypted on disk,
// deleted after 7 days. Doubles as the outbox: unsent records are what still has to be delivered.

import CryptoKit
import Foundation

struct IntruderRecord: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case stranger, spoof }

    var id = UUID()
    var date: Date
    var kind: Kind
    /// Where it happened, already user-facing ("Экран блокировки", "Приложение Telegram").
    var place: String
    var sent = false

    var title: String { kind == .spoof ? "Подделка (фото или экран)" : "Чужое лицо" }
}

final class IntruderStore {
    static let retention: TimeInterval = 7 * 86400
    static let maxRecords = 100

    private let directory: URL
    private let key: SymmetricKey
    private(set) var records: [IntruderRecord] = []

    init(directory: URL, key: SymmetricKey, now: Date = Date()) {
        self.directory = directory
        self.key = key
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = open(indexURL), let decoded = try? JSONDecoder().decode([IntruderRecord].self, from: data) {
            records = decoded
        }
        prune(now: now)
    }

    private var indexURL: URL { directory.appendingPathComponent("index.enc") }
    private func photoURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).jpg.enc") }

    func add(_ record: IntruderRecord, jpeg: Data, now: Date = Date()) {
        seal(jpeg, to: photoURL(record.id))
        records.insert(record, at: 0)
        prune(now: now)
    }

    func photo(_ id: UUID) -> Data? { open(photoURL(id)) }

    var unsent: [IntruderRecord] { records.filter { !$0.sent } }

    func markSent(_ ids: Set<UUID>) {
        for i in records.indices where ids.contains(records[i].id) { records[i].sent = true }
        save()
    }

    func removeAll() {
        records.forEach { try? FileManager.default.removeItem(at: photoURL($0.id)) }
        records = []
        save()
    }

    func prune(now: Date) {
        let keep = records.prefix(Self.maxRecords).filter { now.timeIntervalSince($0.date) < Self.retention }
        let kept = Set(keep.map(\.id))
        for record in records where !kept.contains(record.id) { try? FileManager.default.removeItem(at: photoURL(record.id)) }
        records = Array(keep)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) { seal(data, to: indexURL) }
    }

    private func seal(_ data: Data, to url: URL) {
        guard let sealed = try? AES.GCM.seal(data, using: key).combined else { return }
        try? sealed.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func open(_ url: URL) -> Data? {
        guard let sealed = try? Data(contentsOf: url), let box = try? AES.GCM.SealedBox(combined: sealed) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }
}
