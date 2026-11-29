// The full-screen cover of a locked app: one opaque panel per screen, the main one with controls.

import AppKit
import SwiftUI

/// Takes keyboard focus without activating Peek (the locked app stays "frontmost"), and swallows
/// every key equivalent so shortcuts reach neither the locked app nor Peek's own menu.
private final class LockPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onReturn: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handle(event)
        return true
    }

    override func keyDown(with event: NSEvent) { handle(event) }

    private func handle(_ event: NSEvent) {
        guard event.type == .keyDown else { return }
        if event.keyCode == 53 { onEscape?() }                       // Esc
        if event.keyCode == 36 || event.keyCode == 49 { onReturn?() } // Return, Space
    }
}

@MainActor
final class AppLockOverlay {
    private var panels: [LockPanel] = []
    private var primaryPanel: LockPanel?
    private let coordinator: AppLockCoordinator
    private static let level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)

    init(coordinator: AppLockCoordinator) { self.coordinator = coordinator }

    func show() {
        let primary = NSScreen.main ?? NSScreen.screens.first
        for screen in NSScreen.screens {
            let panel = LockPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
            panel.level = Self.level
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.backgroundColor = .black
            panel.isMovable = false
            panel.hidesOnDeactivate = false
            panel.onEscape = { [weak coordinator] in coordinator?.hideApp() }
            panel.onReturn = { [weak coordinator] in coordinator?.startScan() }
            panel.contentView = NSHostingView(rootView: AppLockView(coordinator: coordinator, showsControls: screen == primary))
            panel.setFrame(screen.frame, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            if screen == primary {
                panel.makeKey()
                primaryPanel = panel
            }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
            panels.append(panel)
        }
    }

    /// The Touch ID sheet must not end up underneath the cover.
    func setBehindSystemDialogs(_ behind: Bool) {
        panels.forEach { $0.level = behind ? .floating : Self.level }
        if !behind {
            primaryPanel?.orderFrontRegardless()
            primaryPanel?.makeKey()
        }
    }

    func close() {
        let closing = panels
        panels = []
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            closing.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            MainActor.assumeIsolated { closing.forEach { $0.orderOut(nil) } }
        })
    }
}

struct AppLockView: View {
    let coordinator: AppLockCoordinator
    let showsControls: Bool
    @State private var shake: CGFloat = 0
    @State private var shown = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.11), .black], startPoint: .top, endPoint: .bottom)
            if showsControls, let app = coordinator.current {
                card(app)
                    .offset(x: shake)
                    .scaleEffect(shown ? 1 : 0.94)
                    .opacity(shown ? 1 : 0)
                    .onAppear { withAnimation(Theme.spring) { shown = true } }
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onChange(of: coordinator.failureCount) { _, _ in playShake() }
    }

    private func card(_ app: ProtectedApp) -> some View {
        VStack(spacing: 18) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable().frame(width: 72, height: 72)
            VStack(spacing: 4) {
                Text(app.name).font(.system(size: 20, weight: .bold))
                Text("Приложение защищено Peek").font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            FaceGlyph(state: glyph, size: 54).frame(height: 76)
            status.frame(minHeight: 44)
            HStack(spacing: 10) {
                if case .lockedOut = coordinator.phase {} else {
                    if case .failed = coordinator.phase {
                        Button("Повторить") { coordinator.startScan() }.buttonStyle(IslandButtonStyle())
                    }
                    Button { coordinator.useTouchID() } label: { Label("Touch ID", systemImage: "touchid") }
                        .buttonStyle(IslandButtonStyle(prominent: false))
                }
                Button("Скрыть приложение") { coordinator.hideApp() }.buttonStyle(IslandButtonStyle(prominent: false))
            }
        }
        .foregroundStyle(.white)
        .padding(32)
        .frame(width: 380)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
    }

    private var glyph: FaceGlyph.State {
        switch coordinator.phase {
        case .scanning: return .scanning
        case .success: return .success
        case .failed, .lockedOut: return .failure
        case .needsTouchID: return .idle
        }
    }

    @ViewBuilder private var status: some View {
        switch coordinator.phase {
        case .scanning(let hint):
            Text(hint).font(.system(size: 14, weight: .semibold))
        case .success:
            Text("Открыто").font(.system(size: 14, weight: .semibold)).foregroundStyle(IslandPalette.green)
        case .failed(let message):
            VStack(spacing: 6) {
                Text(message).font(.system(size: 14, weight: .semibold)).foregroundStyle(.orange)
                attempts
            }
        case .needsTouchID(let reason):
            Text(reason).font(.system(size: 13)).foregroundStyle(.orange).multilineTextAlignment(.center)
        case .lockedOut(let until):
            VStack(spacing: 4) {
                Text("3 неудачные попытки").font(.system(size: 13)).foregroundStyle(IslandPalette.secondary)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("Заблокировано ещё \(max(Int(until.timeIntervalSince(context.date).rounded(.up)), 0)) с")
                        .font(.system(size: 17, weight: .bold)).monospacedDigit().foregroundStyle(.red)
                }
            }
        }
    }

    private var attempts: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(i < coordinator.attemptsLeft ? Color.white.opacity(0.8) : Color.red).frame(width: 7, height: 7)
            }
        }
        .help("Осталось попыток")
    }

    private func playShake() {
        for (i, x) in ([-12, 10, -7, 5, -3, 0] as [CGFloat]).enumerated() {
            withAnimation(.easeInOut(duration: 0.06).delay(Double(i) * 0.06)) { shake = x }
        }
    }
}
