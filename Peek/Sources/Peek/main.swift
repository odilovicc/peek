// Peek — menu-bar app: onboarding in the island, lock-screen face unlock, diagnostics window.
import AppKit
import LocalAuthentication
import SwiftUI

@MainActor
final class AppController: NSObject, NSWindowDelegate {
    let core = PeekCore()
    let island = IslandController()
    private var menu: StatusMenu?
    private var unlocker: UnlockCoordinator?
    private var appLock: AppLockCoordinator?
    private let hotKeys = HotKeyCenter()
    private var onboarding: OnboardingModel?
    private var diagnosticsWindow: NSWindow?
    private var settingsWindow: NSWindow?

    func start() {
        EventLog.log("app", "started · vault: \(core.vault.state) · liveness: \(PeekSettings.liveness.rawValue) · prompts: \(PeekSettings.unlocksSystemPrompts)")
        menu = StatusMenu(core: core, onSetup: { [weak self] in self?.showOnboarding() },
                          onSettings: { [weak self] in self?.showSettings() },
                          onLockApps: { [weak self] in self?.appLock?.lockNow() })
        let unlocker = UnlockCoordinator(core: core, island: island)
        unlocker.onLock = { [weak self] in self?.onboarding?.cancel() }
        unlocker.start()
        self.unlocker = unlocker

        let appLock = AppLockCoordinator(core: core)
        appLock.onLockedInBackground = { [weak self] in self?.confirmLocked() }
        appLock.start()
        self.appLock = appLock
        hotKeys.onAction = { [weak self] action in
            switch action {
            case .lockCurrent: self?.lockCurrentApp()
            case .lockAll: self?.appLock?.lockNow()
            }
        }
        registerHotKeys()

        LoginItem.enableOnFirstInstalledLaunch()
        EventLog.log("app", "path: \(Bundle.main.bundlePath) · login item: \(LoginItem.statusDescription) · camera: \(Permissions.camera) · accessibility: \(Permissions.accessibility)")

        switch core.vault.state {
        case .missing:
            showOnboarding()
        case .locked:
            // Face unlock needs an open session; ask right away instead of failing at the lock screen.
            if !SystemAuthState.requiresManualPassword {
                Task { try? await core.vault.unlock(reason: "включить разблокировку лицом") }
            }
        case .unlocked:
            break
        }
    }

    func showOnboarding() {
        guard onboarding == nil else { return }
        let model = OnboardingModel(core: core)
        model.onResize = { [weak self] size in self?.island.resize(to: size) }
        model.onFinish = { [weak self] in
            self?.island.dismiss()
            self?.onboarding = nil
        }
        onboarding = model
        island.present(OnboardingView(model: model), size: model.size)
    }

    func showSettings() {
        if settingsWindow == nil {
            let model = SettingsModel(core: core)
            model.onSetup = { [weak self] in self?.showOnboarding() }
            model.onDiagnostics = { [weak self] in self?.showDiagnostics() }
            model.onProtectionChanged = { [weak self] in
                self?.appLock?.protectionChanged()
                self?.menu?.refreshLockButton()
            }
            model.onLockApps = { [weak self] in self?.appLock?.lockNow() }
            model.onRecordingShortcut = { [weak self] recording in
                if recording { self?.hotKeys.unregister() } else { self?.registerHotKeys() }
            }
            model.onShortcutsChanged = { [weak self] in self?.menu?.refreshShortcuts() }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 720),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Peek"
            // Web-app look: content runs under a transparent title bar, light appearance.
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .aqua)
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            window.setContentSize(NSSize(width: 1060, height: 720))
            window.center()
            settingsWindow = window
        }
        // An accessory app has no Dock icon or Cmd-Tab entry; show both while settings are open.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Reopening Peek: setup on first run, otherwise the settings window.
    func reopen() {
        if core.vault.state == .missing { showOnboarding() } else { showSettings() }
    }

    /// Short island message after a manual lock when no protected window was in front.
    private func confirmLocked() { showToast(LockedToast()) }

    private func lockCurrentApp() {
        guard let name = appLock?.lockCurrent() else { return }
        showToast(LockedToast(text: "\(name) не в списке защиты", icon: "lock.open"))
    }

    private func registerHotKeys() {
        for action in hotKeys.register() {
            EventLog.log("app", "hotkey \(action.shortcut.display) could not be registered")
        }
    }

    private func showToast(_ toast: LockedToast) {
        guard onboarding == nil, unlocker?.phase == .hidden else { return }
        let top = NotchGeometry.preferred().contentTopPadding
        island.present(toast, size: CGSize(width: 360, height: 56 + top),
                       canvas: CGSize(width: 580, height: 200), takesKeyFocus: false)
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if unlocker?.phase == .hidden, onboarding == nil { island.dismiss() }
        }
    }

    func showDiagnostics() {
        if diagnosticsWindow == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Peek — диагностика"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: DebugView(model: DebugModel(core: core)))
            window.center()
            diagnosticsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        diagnosticsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settingsWindow {
            settingsWindow = nil
            NSApp.setActivationPolicy(.accessory)
            return
        }
        // Drop the hosting view so DebugView.onDisappear releases the camera.
        diagnosticsWindow?.contentView = nil
        diagnosticsWindow = nil
    }
}

/// Minimal menu bar for when the settings window is up: Quit, Close and the editing shortcuts.
@MainActor
func makeMainMenu() -> NSMenu {
    let main = NSMenu()
    func submenu(_ title: String, _ items: [(String, Selector, String)]) {
        let holder = NSMenuItem()
        let menu = NSMenu(title: title)
        for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
        holder.submenu = menu
        main.addItem(holder)
    }
    submenu("Peek", [("Выйти из Peek", #selector(AppDelegate.requestQuit(_:)), "q")])
    submenu("Правка", [("Вырезать", #selector(NSText.cut(_:)), "x"), ("Копировать", #selector(NSText.copy(_:)), "c"),
                       ("Вставить", #selector(NSText.paste(_:)), "v"), ("Выбрать всё", #selector(NSText.selectAll(_:)), "a")])
    submenu("Окно", [("Закрыть", #selector(NSWindow.performClose(_:)), "w")])
    return main
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            NSApp.mainMenu = makeMainMenu()
            let controller = AppController()
            controller.start()
            self.controller = controller
        }
    }

    /// Quitting removes app protection, so with protected apps it takes Touch ID. System logout and
    /// shutdown go through `terminate` directly and are never blocked.
    @objc func requestQuit(_ sender: Any?) {
        guard !AppLockStore.apps.isEmpty else { return NSApp.terminate(sender) }
        Task { @MainActor in
            do {
                try await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                     localizedReason: "выйти из Peek и снять защиту приложений")
                NSApp.terminate(sender)
            } catch {}
        }
    }

    /// Opening Peek again while it runs (Finder, Spotlight, `open`) shows settings — the menu-bar
    /// icon can be hidden behind the notch when the menu bar is crowded.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { controller?.reopen() }
        return false
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
