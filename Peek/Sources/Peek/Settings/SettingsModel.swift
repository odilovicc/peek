// Observable state behind the settings window. Writes go straight to PeekSettings / the vault.
// Anything that WEAKENS protection asks for Touch ID first — biometrics only, no password
// fallback, because Peek itself can fill password prompts.

import AppKit
import AVFoundation
import LocalAuthentication
import Observation
import SwiftUI
import UniformTypeIdentifiers

struct CameraOption: Identifiable, Hashable {
    let id: String
    let name: String
}

@MainActor
@Observable
final class SettingsModel {
    let core: PeekCore
    var onSetup: () -> Void = {}
    var onDiagnostics: () -> Void = {}
    var onProtectionChanged: () -> Void = {}
    var onLockApps: () -> Void = {}
    var onRecordingShortcut: (Bool) -> Void = { _ in }
    var onShortcutsChanged: () -> Void = {}
    private(set) var shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, $0.shortcut) })
    private(set) var protectedApps = AppLockStore.apps
    private(set) var relockMinutes = AppLockStore.relockMinutes

    private(set) var liveness = PeekSettings.liveness
    private(set) var threshold = PeekSettings.matchThreshold
    var scansOnWake = PeekSettings.scansOnWake { didSet { PeekSettings.scansOnWake = scansOnWake; note("scan on wake", scansOnWake) } }
    var scansOnManualLock = PeekSettings.scansOnManualLock { didSet { PeekSettings.scansOnManualLock = scansOnManualLock; note("scan on manual lock", scansOnManualLock) } }
    var scansOnTouch = PeekSettings.scansOnTouch { didSet { PeekSettings.scansOnTouch = scansOnTouch; note("scan on touch", scansOnTouch) } }
    var systemPrompts = PeekSettings.unlocksSystemPrompts { didSet { PeekSettings.unlocksSystemPrompts = systemPrompts; note("system prompts", systemPrompts) } }
    var haptics = PeekSettings.haptics { didSet { PeekSettings.haptics = haptics } }
    var scanTimeout = PeekSettings.scanTimeout { didSet { PeekSettings.scanTimeout = scanTimeout } }
    private(set) var sessionHours = PeekSettings.sessionHours
    var cameraID = UserDefaults.standard.string(forKey: CameraManager.preferredCameraKey) ?? "" {
        didSet {
            if cameraID.isEmpty { UserDefaults.standard.removeObject(forKey: CameraManager.preferredCameraKey) }
            else { UserDefaults.standard.set(cameraID, forKey: CameraManager.preferredCameraKey) }
        }
    }
    private(set) var cameras: [CameraOption] = []
    private(set) var loginEnabled = LoginItem.isEnabled
    private(set) var cameraGranted = false
    private(set) var accessibilityGranted = false
    private(set) var journal: [String] = []
    private(set) var activity: [ActivityItem] = []
    private(set) var stats = ActivityStats()
    /// When the activity screen was last open — the sidebar badge counts only newer refusals.
    private(set) var activitySeenAt = UserDefaults.standard.object(forKey: "Peek.activitySeenAt") as? Date ?? .distantPast
    /// Result line under the current page ("Пароль сохранён", errors…).
    private(set) var message: String?

    init(core: PeekCore) { self.core = core }

    func refresh() {
        cameraGranted = Permissions.camera == .granted
        accessibilityGranted = Permissions.accessibility
        loginEnabled = LoginItem.isEnabled
        cameras = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified
        ).devices.map { CameraOption(id: $0.uniqueID, name: $0.localizedName) }
    }

    func clearMessage() { message = nil }

    var sessionDetail: String {
        if case .unlocked(let until) = core.vault.state, core.vault.isUnlocked {
            return "До \(until.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ru_RU"))))"
        }
        return core.vault.state == .missing ? "Peek не настроен" : "Вход лицом не работает"
    }

    // MARK: Face / vault

    var identity: FaceIdentity? { core.vault.contents?.identities.first }
    var hasPassword: Bool { core.vault.contents?.password?.isEmpty == false }

    func openSession() { run { try await self.core.vault.unlock() } }
    func closeSession() { core.vault.lock() }

    func deleteFace() {
        run {
            try await self.requireTouchID("удалить сохранённое лицо")
            try self.core.vault.update { $0.identities = [] }
            EventLog.log("setup", "face deleted")
            self.message = "Лицо удалено"
        }
    }

    func resetEverything() {
        run {
            try await self.requireTouchID("удалить лицо и пароль из Peek")
            try self.core.vault.reset()
            EventLog.log("setup", "vault reset")
            self.message = "Все данные удалены"
        }
    }

    func changePassword(_ password: String) {
        run {
            guard !password.isEmpty else { return }
            guard await PasswordVerifier.verify(password) else {
                self.message = "❌ Неверный пароль"
                return
            }
            if !self.core.vault.isUnlocked { try await self.core.vault.unlock(reason: "обновить пароль в Peek") }
            try self.core.vault.update { $0.password = Data(password.utf8) }
            EventLog.log("setup", "password updated")
            self.message = "Пароль сохранён"
        }
    }

    // MARK: Security

    func setLiveness(_ next: LivenessSetting) {
        guard next != liveness else { return }
        run {
            if next.strength < self.liveness.strength { try await self.requireTouchID("ослабить проверку живого лица") }
            PeekSettings.liveness = next
            self.liveness = next
            EventLog.log("settings", "liveness → \(next.rawValue)")
        }
    }

    /// Live value while dragging; nothing is stored until `commitThreshold`.
    func previewThreshold(_ value: Float) { threshold = value }

    func commitThreshold() {
        let next = threshold, old = PeekSettings.matchThreshold
        guard next != old else { return }
        run {
            if next < old {
                do { try await self.requireTouchID("снизить строгость распознавания") }
                catch { self.threshold = old; throw error }
            }
            PeekSettings.matchThreshold = next
            EventLog.log("settings", String(format: "match threshold → %.2f", next))
        }
    }

    func setSessionHours(_ hours: Int) {
        guard hours != sessionHours else { return }
        run {
            if hours > self.sessionHours { try await self.requireTouchID("продлить сессию Peek") }
            PeekSettings.sessionHours = hours
            self.sessionHours = hours
            self.core.vault.sessionDuration = TimeInterval(hours * 3600)
            EventLog.log("settings", "session → \(hours) h")
            self.message = "Применится со следующего открытия сессии"
        }
    }

    // MARK: Alerts

    var alerts: AlertCenter { core.alerts }

    /// Turning alerts off, disconnecting or erasing history is what an intruder would do first.
    func setAlertsEnabled(_ enabled: Bool) {
        run {
            if !enabled { try await self.requireTouchID("выключить оповещения") }
            self.core.alerts.isEnabled = enabled
        }
    }

    func disconnectTelegram() {
        run {
            try await self.requireTouchID("отключить Telegram")
            self.core.alerts.disconnect()
        }
    }

    func reconnectTelegram(token: String) {
        run {
            if self.core.alerts.isConnected { try await self.requireTouchID("заменить Telegram-бота") }
            self.core.alerts.connect(token: token)
        }
    }

    func clearAttempts() {
        run {
            try await self.requireTouchID("удалить историю попыток")
            self.core.alerts.clearHistory()
        }
    }

    // MARK: Shortcuts

    func setShortcut(_ shortcut: Shortcut, for action: ShortcutAction) {
        if let other = shortcuts.first(where: { $0.key != action && $0.value == shortcut })?.key {
            message = "❌ \(shortcut.display) уже занято: «\(other.title)»"
            return
        }
        action.shortcut = shortcut
        shortcuts[action] = shortcut
        onShortcutsChanged()
        onRecordingShortcut(false)   // re-register with the new combination
        EventLog.log("settings", "shortcut \(action.rawValue) → \(shortcut.display)")
    }

    // MARK: App lock

    func addApps() {
        let panel = NSOpenPanel()
        panel.title = "Какие приложения защитить?"
        panel.prompt = "Защитить"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let strict = NSButton(checkboxWithTitle: "Строгий режим — закрывать полностью: окна и меню (без него только размытие)",
                              target: nil, action: nil)
        strict.frame = NSRect(x: 0, y: 0, width: 520, height: 32)
        panel.accessoryView = strict
        panel.isAccessoryViewDisclosed = true
        guard panel.runModal() == .OK else { return }
        var apps = AppLockStore.apps
        var refused: [String] = []
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            if AppLockStore.forbidden.contains(id) { refused.append(name); continue }
            if !apps.contains(where: { $0.bundleID == id }) {
                apps.append(ProtectedApp(bundleID: id, name: name, path: url.path, fullCover: strict.state == .on))
                EventLog.log("applock", "protection added: \(name)\(strict.state == .on ? " (strict)" : "")")
            }
        }
        save(apps)
        if !refused.isEmpty { message = "❌ Нельзя защитить: \(refused.joined(separator: ", "))" }
    }

    func setFullCover(_ app: ProtectedApp, _ enabled: Bool) {
        run {
            if !enabled { try await self.requireTouchID("выключить строгий режим для \(app.name)") }
            self.save(AppLockStore.apps.map { entry in
                var entry = entry
                if entry.bundleID == app.bundleID { entry.fullCover = enabled }
                return entry
            })
            EventLog.log("settings", "strict mode \(app.name) → \(enabled)")
        }
    }

    func removeApp(_ app: ProtectedApp) {
        run {
            try await self.requireTouchID("снять защиту с \(app.name)")
            self.save(AppLockStore.apps.filter { $0 != app })
            EventLog.log("applock", "protection removed: \(app.name)")
        }
    }

    func setRelockMinutes(_ minutes: Int) {
        guard minutes != relockMinutes else { return }
        run {
            if minutes > self.relockMinutes { try await self.requireTouchID("реже спрашивать лицо") }
            AppLockStore.relockMinutes = minutes
            self.relockMinutes = minutes
            self.onProtectionChanged()
            EventLog.log("settings", "app relock → \(minutes) min")
        }
    }

    private func save(_ apps: [ProtectedApp]) {
        AppLockStore.apps = apps
        withAnimation(Theme.spring) { protectedApps = apps }
        onProtectionChanged()
    }

    // MARK: General

    func setLogin(_ enabled: Bool) {
        LoginItem.setEnabled(enabled)
        loginEnabled = LoginItem.isEnabled
    }

    // MARK: Journal

    func loadJournal() {
        let text = (try? String(contentsOf: EventLog.url, encoding: .utf8)) ?? ""
        journal = text.split(separator: "\n").suffix(300).reversed().map(String.init)
        let items = Activity.items(from: text)
        if items != activity { withAnimation(Theme.spring) { activity = items; stats = Activity.stats(from: text) } }
    }

    func markActivitySeen() {
        activitySeenAt = Date()
        UserDefaults.standard.set(activitySeenAt, forKey: "Peek.activitySeenAt")
    }

    func revealJournal() { NSWorkspace.shared.open(EventLog.url) }

    // MARK: Helpers

    private func requireTouchID(_ reason: String) async throws {
        try await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
    }

    private func note(_ name: String, _ value: Bool) { EventLog.log("settings", "\(name) → \(value)") }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        message = nil
        Task {
            do { try await action() }
            catch let error as LAError where error.code == .userCancel || error.code == .appCancel {}
            catch { message = "❌ \(error.localizedDescription)" }
        }
    }
}
