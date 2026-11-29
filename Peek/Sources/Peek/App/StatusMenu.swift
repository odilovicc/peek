// Menu-bar item: state line + actions. Rebuilt every time it opens so it always reflects the vault.

import AppKit

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let core: PeekCore
    private let onSetup: () -> Void
    private let onDiagnostics: () -> Void

    init(core: PeekCore, onSetup: @escaping () -> Void, onDiagnostics: @escaping () -> Void) {
        self.core = core
        self.onSetup = onSetup
        self.onDiagnostics = onDiagnostics
        super.init()
        item.button?.image = NSImage(systemSymbolName: "faceid", accessibilityDescription: "Peek")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if core.vault.state == .locked || (core.vault.state != .missing && !core.vault.isUnlocked) {
            menu.addItem(action("Открыть сессию (Touch ID)", #selector(unlock)))
        }
        menu.addItem(.separator())
        menu.addItem(action(core.vault.state == .missing ? "Настроить Peek…" : "Перенастроить лицо и пароль…", #selector(setup)))
        menu.addItem(.separator())
        let livenessItem = NSMenuItem(title: "Проверка живого лица", action: nil, keyEquivalent: "")
        let livenessMenu = NSMenu()
        for setting in LivenessSetting.allCases {
            let item = action(setting.title, #selector(setLiveness(_:)))
            item.representedObject = setting.rawValue
            item.state = PeekSettings.liveness == setting ? .on : .off
            livenessMenu.addItem(item)
        }
        livenessItem.submenu = livenessMenu
        menu.addItem(livenessItem)
        let prompts = action("Заполнять системные окна пароля", #selector(togglePrompts))
        prompts.state = PeekSettings.unlocksSystemPrompts ? .on : .off
        menu.addItem(prompts)
        if LoginItem.isInstalled {
            let login = action("Запускать при входе в систему", #selector(toggleLogin))
            login.state = LoginItem.isEnabled ? .on : .off
            menu.addItem(login)
        }
        menu.addItem(.separator())
        menu.addItem(action("Диагностика…", #selector(diagnostics)))
        menu.addItem(action("Открыть журнал", #selector(openLog)))
        menu.addItem(.separator())
        menu.addItem(action("Выйти из Peek", #selector(quit), key: "q"))
    }

    private var statusLine: String {
        switch core.vault.state {
        case .missing: return "Peek не настроен"
        case .locked: return "Сессия закрыта — нужен Touch ID"
        case .unlocked(let until):
            guard core.vault.isUnlocked else { return "Сессия истекла — нужен Touch ID" }
            let time = until.formatted(date: .omitted, time: .shortened)
            return core.isSetUp ? "Peek готов · сессия до \(time)" : "Peek не настроен до конца"
        }
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func unlock() { Task { try? await core.vault.unlock() } }
    @objc private func setup() { onSetup() }
    @objc private func diagnostics() { onDiagnostics() }
    @objc private func setLiveness(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let setting = LivenessSetting(rawValue: raw) {
            PeekSettings.liveness = setting
            EventLog.log("settings", "liveness → \(setting.rawValue)")
        }
    }
    @objc private func togglePrompts() {
        PeekSettings.unlocksSystemPrompts.toggle()
        EventLog.log("settings", "system prompts → \(PeekSettings.unlocksSystemPrompts)")
    }
    @objc private func openLog() { NSWorkspace.shared.open(EventLog.url) }
    @objc private func toggleLogin() { LoginItem.setEnabled(!LoginItem.isEnabled) }
    @objc private func quit() { NSApp.terminate(nil) }
}
