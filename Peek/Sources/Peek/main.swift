// Peek — menu-bar app. Milestone 3: onboarding in the island + diagnostics window.
// The lock-screen scanner arrives in milestone 4.
import AppKit
import SwiftUI

@MainActor
final class AppController: NSObject, NSWindowDelegate {
    let core = PeekCore()
    let island = IslandController()
    private var menu: StatusMenu?
    private var onboarding: OnboardingModel?
    private var diagnosticsWindow: NSWindow?

    func start() {
        menu = StatusMenu(core: core, onSetup: { [weak self] in self?.showOnboarding() },
                          onDiagnostics: { [weak self] in self?.showDiagnostics() })
        if core.vault.state == .missing {
            showOnboarding()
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
        // Drop the hosting view so DebugView.onDisappear releases the camera.
        diagnosticsWindow?.contentView = nil
        diagnosticsWindow = nil
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let controller = AppController()
            controller.start()
            self.controller = controller
        }
    }

    /// Opening Peek again while it runs (Finder, Spotlight, `open`) shows setup — the menu-bar
    /// icon can be hidden behind the notch when the menu bar is crowded.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { controller?.showOnboarding() }
        return false
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
