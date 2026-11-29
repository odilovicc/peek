// Menu-bar item: state line + actions. Rebuilt every time it opens so it always reflects the vault.

import AppKit

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let core: PeekCore
    private let onSetup: () -> Void
    private let onSettings: () -> Void

    init(core: PeekCore, onSetup: @escaping () -> Void, onSettings: @escaping () -> Void) {
        self.core = core
        self.onSetup = onSetup
        self.onSettings = onSettings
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
        if core.vault.state == .missing {
            menu.addItem(action("Настроить Peek…", #selector(setup)))
        }
        menu.addItem(action("Настройки…", #selector(settings), key: ","))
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
    @objc private func settings() { onSettings() }
    @objc private func quit() { (NSApp.delegate as? AppDelegate)?.requestQuit(nil) }
}
