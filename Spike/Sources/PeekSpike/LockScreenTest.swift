// Spikes 2 + 3: show a window ON the lock screen (private SkyLight), then type the password
// into the lock screen field via CGEvent. Every event is appended to ~/Library/Logs/PeekSpike.log
// so the result can be read after unlocking.

import AppKit
import SwiftUI

@MainActor
final class LockScreenTest: ObservableObject {
    @Published var password = ""
    @Published var autoType = false
    @Published var typeDelay = 3.0
    @Published var lines: [String] = []

    private var overlay: NSPanel?
    private var lockedAt: Date?
    private var typeTask: Task<Void, Never>?
    private let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/PeekSpike.log")

    init() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didLock() }
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didUnlock() }
        }
        log("App started. SkyLight loaded: \(SkyLight.shared != nil). Accessibility: \(KeystrokeInjector.isAccessibilityTrusted())")
    }

    func log(_ s: String) {
        let line = "\(Date().formatted(date: .omitted, time: .standard))  \(s)"
        lines.append(line)
        if let data = (line + "\n").data(using: .utf8) {
            if let h = try? FileHandle(forWritingTo: logURL) {
                h.seekToEndOfFile(); h.write(data); try? h.close()
            } else {
                try? data.write(to: logURL)
            }
        }
    }

    private func didLock() {
        lockedAt = Date()
        log("🔒 screenIsLocked")
        showOverlay(onLockScreen: true)
        guard autoType else { log("auto-type disabled, waiting for manual unlock"); return }
        guard !password.isEmpty else { log("⚠️ auto-type on, but password empty"); return }
        let pw = Data(password.utf8)
        let delay = typeDelay
        typeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.log("⌨️ typing password (\(pw.count) bytes) + Return")
            do {
                try await Task.detached { try KeystrokeInjector.typeAndReturn(pw) }.value
                self?.log("⌨️ typing finished without error")
            } catch {
                self?.log("❌ typing failed: \(error.localizedDescription)")
            }
        }
    }

    private func didUnlock() {
        typeTask?.cancel()
        let secs = lockedAt.map { String(format: "%.1f", Date().timeIntervalSince($0)) } ?? "?"
        log("🔓 screenIsUnlocked after \(secs)s")
        hideOverlay()
        lockedAt = nil
    }

    func showOverlay(onLockScreen: Bool) {
        let panel = overlay ?? makeOverlay()
        overlay = panel
        let screen = NSScreen.screens.first(where: { $0.localizedName.contains("Built-in") }) ?? NSScreen.main!
        let size = panel.frame.size
        let top = screen.frame.maxY - (screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : 24) - size.height - 8
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - size.width / 2, y: top))
        panel.orderFrontRegardless()
        if onLockScreen {
            if let sky = SkyLight.shared { sky.delegate(panel); log("overlay delegated to SkyLight space") }
            else { log("❌ SkyLight unavailable — overlay will not show on lock screen") }
        }
    }

    func hideOverlay() {
        guard let overlay else { return }
        SkyLight.shared?.undelegate(overlay)
        overlay.orderOut(nil)
    }

    private func makeOverlay() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 44),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        let view = Text("👀 Peek: visible on lock screen")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 300, height: 44)
            .background(Capsule().fill(.black))
        panel.contentView = NSHostingView(rootView: view)
        return panel
    }
}
