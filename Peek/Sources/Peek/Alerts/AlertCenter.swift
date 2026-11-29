// Records intrusions and delivers them to Telegram.
//
// Delivery: the first alert goes immediately; further ones within `cooldown` are batched into one
// message ("ещё N попыток") so a determined intruder doesn't flood the phone. Undelivered records
// stay queued (encrypted) and are retried with backoff and whenever the network comes back.

import AppKit
import CryptoKit
import Network
import Observation

@MainActor
@Observable
final class AlertCenter {
    enum Pairing: Equatable {
        case notConnected
        case checking
        /// Waiting for the code to arrive from the phone.
        case waiting(botUsername: String, code: String)
        case connected(botUsername: String)
        case failed(String)
    }

    static let cooldown: TimeInterval = 60

    private(set) var pairing: Pairing = .notConnected
    private(set) var records: [IntruderRecord] = []
    private(set) var lastError: String?
    var isEnabled = UserDefaults.standard.object(forKey: "Peek.alertsEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "Peek.alertsEnabled")
            EventLog.log("alert", "sending \(isEnabled ? "on" : "off")")
        }
    }

    private let store: IntruderStore
    private let secrets: SecretStore?
    private var token: String?
    private var chatID: Int64?
    private var lastSentAt = Date.distantPast
    private var deliveryTask: Task<Void, Never>?
    private var pairingTask: Task<Void, Never>?
    private let network = NWPathMonitor()

    init() {
        // Read both secrets once at launch; nothing here ever shows a prompt.
        let secrets = SecretStore.openDefault()
        self.secrets = secrets
        // One-time move of what v0.8 left in the login Keychain.
        if !UserDefaults.standard.bool(forKey: "Peek.secretsMigrated"), let secrets {
            for name in ["attempts-key", "telegram-token"] where secrets.data(name) == nil {
                if let old = Keychain.take(name) {
                    secrets.set(old, for: name)
                    EventLog.log("alert", "moved \(name) out of the Keychain")
                }
            }
            // If access was refused the items are still there: try again on the next launch.
            let done = !Keychain.contains("attempts-key") && !Keychain.contains("telegram-token")
            UserDefaults.standard.set(done, forKey: "Peek.secretsMigrated")
        }
        let keyData = secrets?.data("attempts-key") ?? {
            let fresh = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            if !Keychain.contains("attempts-key") { secrets?.set(fresh, for: "attempts-key") }
            return fresh
        }()
        store = IntruderStore(directory: Vault.defaultDirectory.appendingPathComponent("attempts", isDirectory: true),
                              key: SymmetricKey(data: keyData))
        records = store.records
        token = secrets?.data("telegram-token").map { String(decoding: $0, as: UTF8.self) }
        chatID = (UserDefaults.standard.object(forKey: "Peek.telegramChat") as? NSNumber)?.int64Value
        if token != nil, chatID != nil {
            pairing = .connected(botUsername: UserDefaults.standard.string(forKey: "Peek.telegramBot") ?? "бот")
        }
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.deliver() }
        }
        network.start(queue: .global(qos: .utility))
    }

    var isConnected: Bool { token != nil && chatID != nil }

    // MARK: Intrusions

    func report(_ kind: IntruderRecord.Kind, place: String, jpeg: Data) {
        let record = IntruderRecord(date: Date(), kind: kind, place: place)
        store.add(record, jpeg: jpeg)
        records = store.records
        EventLog.log("alert", "recorded \(kind.rawValue) · \(place)")
        deliver()
    }

    func photo(_ record: IntruderRecord) -> NSImage? { store.photo(record.id).flatMap(NSImage.init(data:)) }

    func clearHistory() {
        store.removeAll()
        records = []
        EventLog.log("alert", "history cleared")
    }

    // MARK: Delivery

    static func caption(for unsent: [IntruderRecord]) -> String {
        guard let latest = unsent.first else { return "" }
        let time = latest.date.formatted(.dateTime.day().month(.wide).hour().minute().locale(Locale(identifier: "ru_RU")))
        var text = "⚠️ Peek: \(latest.title.lowercased())\nГде: \(latest.place)\nКогда: \(time)"
        if unsent.count > 1 { text += "\nПопыток с прошлого сообщения: \(unsent.count)" }
        return text
    }

    private func deliver() {
        guard deliveryTask == nil, isEnabled, isConnected, !store.unsent.isEmpty else { return }
        deliveryTask = Task { [weak self] in
            var backoff: TimeInterval = 5
            while let self, !Task.isCancelled, self.isEnabled, let token = self.token, let chat = self.chatID {
                let wait = Self.cooldown - Date().timeIntervalSince(self.lastSentAt)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                let unsent = self.store.unsent
                guard let latest = unsent.first, let jpeg = self.store.photo(latest.id) else { break }
                do {
                    try await TelegramClient(token: token).sendPhoto(jpeg, caption: Self.caption(for: unsent), to: chat)
                    self.store.markSent(Set(unsent.map(\.id)))
                    self.records = self.store.records
                    self.lastSentAt = Date()
                    self.lastError = nil
                    backoff = 5
                    EventLog.log("alert", "sent to Telegram (\(unsent.count) attempt(s))")
                } catch {
                    self.lastError = error.localizedDescription
                    EventLog.log("alert", "send failed: \(error.localizedDescription) · retry in \(Int(backoff))s")
                    try? await Task.sleep(for: .seconds(backoff))
                    backoff = min(backoff * 2, 600)
                }
            }
            self?.deliveryTask = nil
        }
    }

    // MARK: Pairing

    /// Step 1: validate the token, then wait for the pairing code from the phone.
    func connect(token raw: String) {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        pairingTask?.cancel()
        pairing = .checking
        pairingTask = Task {
            do {
                let client = TelegramClient(token: candidate)
                let bot = try await client.getMe()
                let code = String(format: "%06d", Int.random(in: 0...999_999))
                pairing = .waiting(botUsername: bot.username, code: code)
                for _ in 0..<150 {   // 5 minutes
                    try await Task.sleep(for: .seconds(2))
                    if let chat = try await client.pairedChat(code: code) {
                        finishPairing(token: candidate, chat: chat, bot: bot.username)
                        try await client.sendMessage("✅ Peek подключён. Сюда придут фото, если кто-то чужой попробует открыть твой Mac.", to: chat)
                        return
                    }
                }
                pairing = .failed("Код не пришёл за 5 минут. Попробуй ещё раз.")
            } catch is CancellationError {
            } catch {
                pairing = .failed(error.localizedDescription)
            }
        }
    }

    private func finishPairing(token: String, chat: Int64, bot: String) {
        self.token = token
        chatID = chat
        secrets?.set(Data(token.utf8), for: "telegram-token")
        UserDefaults.standard.set(NSNumber(value: chat), forKey: "Peek.telegramChat")
        UserDefaults.standard.set(bot, forKey: "Peek.telegramBot")
        pairing = .connected(botUsername: bot)
        EventLog.log("alert", "Telegram connected (@\(bot))")
        deliver()
    }

    func cancelPairing() {
        pairingTask?.cancel()
        pairing = isConnected ? .connected(botUsername: UserDefaults.standard.string(forKey: "Peek.telegramBot") ?? "бот") : .notConnected
    }

    func disconnect() {
        pairingTask?.cancel()
        deliveryTask?.cancel()
        deliveryTask = nil
        token = nil
        chatID = nil
        secrets?.set(nil, for: "telegram-token")
        UserDefaults.standard.removeObject(forKey: "Peek.telegramChat")
        UserDefaults.standard.removeObject(forKey: "Peek.telegramBot")
        pairing = .notConnected
        EventLog.log("alert", "Telegram disconnected")
    }

    func sendTest() {
        guard let token, let chat = chatID else { return }
        Task {
            do {
                try await TelegramClient(token: token).sendMessage("🔔 Проверка связи Peek — всё работает.", to: chat)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
        }
    }
}
