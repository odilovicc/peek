import CryptoKit
import Foundation
import Testing
@testable import Peek

@Suite struct InputTriggerTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func ignoresInputDuringGraceAndWhenNothingNew() {
        var t = InputTrigger(lockedAt: t0)
        let duringGrace = t.update(idle: 0.1, now: t0 + 1)     // still the ⌃⌘Q fingers
        let nothingNew = t.update(idle: 30, now: t0 + 31)
        #expect(!duringGrace)
        #expect(!nothingNew)
    }

    @Test func newInputAfterGraceStartsScan() {
        var t = InputTrigger(lockedAt: t0)
        let first = t.update(idle: 0.1, now: t0 + 60)
        let sameEvent = t.update(idle: 1.1, now: t0 + 61)
        #expect(first)
        #expect(!sameEvent)
    }

    @Test func cooldownAfterScan() {
        var t = InputTrigger(lockedAt: t0)
        let first = t.update(idle: 0.1, now: t0 + 60)
        t.scanEnded(now: t0 + 65)
        let tooSoon = t.update(idle: 0.1, now: t0 + 68)
        let later = t.update(idle: 0.1, now: t0 + 74)
        #expect(first)
        #expect(!tooSoon)
        #expect(later)
    }
}

@Suite struct IntruderStoreTests {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("peek-alerts-\(UUID().uuidString)")
    private let key = SymmetricKey(size: .bits256)
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func record(_ age: TimeInterval = 0) -> IntruderRecord {
        IntruderRecord(date: now - age, kind: .stranger, place: "Экран блокировки")
    }

    @Test func persistsEncryptedAndReloads() throws {
        let store = IntruderStore(directory: dir, key: key, now: now)
        let r = record()
        store.add(r, jpeg: Data("JPEG-BYTES".utf8), now: now)
        let reopened = IntruderStore(directory: dir, key: key, now: now)
        #expect(reopened.records == [r])
        #expect(reopened.photo(r.id) == Data("JPEG-BYTES".utf8))
        let onDisk = try Data(contentsOf: dir.appendingPathComponent("\(r.id.uuidString).jpg.enc"))
        #expect(onDisk.range(of: Data("JPEG-BYTES".utf8)) == nil)
    }

    @Test func deletesAfterSevenDays() {
        let store = IntruderStore(directory: dir, key: key, now: now)
        let old = record(8 * 86400), fresh = record(3600)
        store.add(old, jpeg: Data([1]), now: now - 8 * 86400)
        store.add(fresh, jpeg: Data([2]), now: now)
        #expect(store.records.map(\.id) == [fresh.id])
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(old.id.uuidString).jpg.enc").path))
    }

    @Test func unsentQueue() {
        let store = IntruderStore(directory: dir, key: key, now: now)
        let a = record(), b = record()
        store.add(a, jpeg: Data([1]), now: now)
        store.add(b, jpeg: Data([2]), now: now)
        #expect(store.unsent.count == 2)
        store.markSent([a.id])
        #expect(store.unsent.map(\.id) == [b.id])
    }
}

@Suite struct TelegramTests {
    @Test func pairsOnlyTheChatThatSentTheCode() throws {
        let json = Data(#"""
        [{"message":{"chat":{"id":111,"type":"private"},"text":"/start"}},
         {"message":{"chat":{"id":222,"type":"group"},"text":"123456"}},
         {"message":{"chat":{"id":333,"type":"private"},"text":"/start 123456"}},
         {"message":{"chat":{"id":444,"type":"private"},"text":"999999"}}]
        """#.utf8)
        let updates = try JSONDecoder().decode([TelegramClient.Update].self, from: json)
        #expect(TelegramClient.chat(in: updates, code: "123456") == 333)
        #expect(TelegramClient.chat(in: updates, code: "000000") == nil)
    }

    @Test func tokenFormatIsChecked() {
        #expect(TelegramClient.isPlausibleToken("123456789:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"))
        #expect(!TelegramClient.isPlausibleToken("123456789"))
        #expect(!TelegramClient.isPlausibleToken("123456789:abc/../getMe?x=aaaaaaaaaaaaaaaaaaaaaa"))
    }

    @Test func multipartCarriesFieldsAndPhoto() {
        let body = TelegramClient.multipart(["chat_id": "1"], file: ("photo", "a.jpg", Data("IMG".utf8)), boundary: "b")
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains("name=\"chat_id\"\r\n\r\n1\r\n"))
        #expect(text.contains("filename=\"a.jpg\""))
        #expect(text.hasSuffix("--b--\r\n"))
    }

    @MainActor @Test func captionBatchesAttempts() {
        let r = IntruderRecord(date: Date(), kind: .spoof, place: "Приложение Telegram")
        let caption = AlertCenter.caption(for: [r, r, r])
        #expect(caption.contains("подделка"))
        #expect(caption.contains("Приложение Telegram"))
        #expect(caption.contains("Попыток с прошлого сообщения: 3"))
    }
}

@Suite struct SecretStoreTests {
    @Test func roundTripsEncryptedAndDeletes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("peek-secrets-\(UUID().uuidString)")
        let key = SymmetricKey(size: .bits256)
        let store = SecretStore(directory: dir, key: key)
        store.set(Data("123456:TOKEN".utf8), for: "telegram-token")
        #expect(SecretStore(directory: dir, key: key).data("telegram-token") == Data("123456:TOKEN".utf8))
        let raw = try Data(contentsOf: dir.appendingPathComponent("telegram-token.enc"))
        #expect(raw.range(of: Data("TOKEN".utf8)) == nil)
        #expect(SecretStore(directory: dir, key: SymmetricKey(size: .bits256)).data("telegram-token") == nil)
        store.set(nil, for: "telegram-token")
        #expect(store.data("telegram-token") == nil)
    }
}
