// Owns the transparent panel pinned to the top of the screen and the island's expand/collapse
// lifecycle. Content (onboarding, lock-screen scanner) plugs in as a view.

import AppKit
import SwiftUI

final class IslandPanel: NSPanel {
    var acceptsKey = true
    override var canBecomeKey: Bool { acceptsKey }   // the password field needs keyboard focus
    override var canBecomeMain: Bool { false }
    /// Let the panel sit over the menu bar / notch instead of being pushed below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
@Observable
final class IslandController {
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.78)
    nonisolated static let defaultCanvas = CGSize(width: 620, height: 520)

    private(set) var geometry = NotchGeometry.preferred()
    private(set) var isExpanded = false
    private(set) var content: AnyView?
    /// Panel size: the largest island this presentation can grow to, plus shadow room.
    private(set) var canvas = IslandController.defaultCanvas
    /// Size of the island body while expanded.
    private(set) var expandedSize = CGSize(width: 360, height: 180)

    private var panel: IslandPanel?
    private var dismissTask: Task<Void, Never>?
    private var onLockScreen = false
    private var passthroughTimer: Timer?

    var currentSize: CGSize { isExpanded ? expandedSize : geometry.restingSize }

    /// - onLockScreen: moves the panel into the SkyLight space that renders above the lock screen.
    /// - takesKeyFocus: false on the lock screen, where loginwindow's password field must keep focus.
    func present<Content: View>(_ view: Content, size: CGSize, canvas: CGSize = IslandController.defaultCanvas,
                                onLockScreen: Bool = false, takesKeyFocus: Bool = true) {
        dismissTask?.cancel()
        if self.onLockScreen, !onLockScreen, let panel { SkyLight.shared?.undelegate(panel) }
        geometry = NotchGeometry.preferred()
        self.canvas = canvas
        self.onLockScreen = onLockScreen
        content = AnyView(view)
        expandedSize = size

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.acceptsKey = takesKeyFocus
        position(panel)
        panel.orderFrontRegardless()
        if onLockScreen { SkyLight.shared?.delegate(panel) }
        if takesKeyFocus { panel.makeKey() }
        startPassthrough()
        // Next runloop so SwiftUI first renders the resting notch, then springs open.
        DispatchQueue.main.async { withAnimation(Self.spring) { self.isExpanded = true } }
    }

    func resize(to size: CGSize) {
        withAnimation(Self.spring) { expandedSize = size }
    }

    func dismiss() {
        withAnimation(Self.spring) { isExpanded = false }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled, let panel = self.panel else { return }
            if self.onLockScreen { SkyLight.shared?.undelegate(panel) }
            self.onLockScreen = false
            panel.orderOut(nil)
            self.content = nil
            self.stopPassthrough()
        }
    }

    // MARK: Panel

    private func position(_ panel: NSPanel) {
        let screen = geometry.screen.frame
        let origin = NSPoint(x: screen.midX - canvas.width / 2, y: screen.maxY - geometry.topInset - canvas.height)
        panel.setFrame(NSRect(origin: origin, size: canvas), display: true)
    }

    private func makePanel() -> IslandPanel {
        let panel = IslandPanel(contentRect: NSRect(origin: .zero, size: canvas),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.contentView = NSHostingView(rootView: IslandView(controller: self))
        return panel
    }

    // MARK: Click-through
    //
    // macOS routes clicks by window frame, not by drawn pixels, so the transparent canvas would
    // swallow clicks meant for the menu bar or windows below. Poll the cursor and only accept mouse
    // events while it is over the island itself. (Idea from Glance's NotchWindowController.)

    private func startPassthrough() {
        guard passthroughTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePassthrough() }
        }
        RunLoop.main.add(timer, forMode: .common)
        passthroughTimer = timer
        updatePassthrough()
    }

    private func stopPassthrough() {
        passthroughTimer?.invalidate()
        passthroughTimer = nil
    }

    private func updatePassthrough() {
        guard let panel else { return }
        let screen = geometry.screen.frame
        let size = currentSize
        let width = size.width + 2 * geometry.flare
        let island = NSRect(x: screen.midX - width / 2, y: screen.maxY - geometry.topInset - size.height,
                            width: width, height: size.height).insetBy(dx: -6, dy: -6)
        let ignore = !island.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }
}

struct IslandView: View {
    let controller: IslandController

    var body: some View {
        let g = controller.geometry
        let size = controller.currentSize
        let expanded = controller.isExpanded
        let radius: CGFloat = expanded ? min(34, size.height / 2.6) : (g.style == .notch ? 10 : 16)
        VStack(spacing: 0) {
            IslandShape(flare: g.flare, bottomRadius: radius, style: g.style)
                .fill(Color.black)
                .frame(width: size.width + 2 * g.flare, height: size.height)
                .shadow(color: .black.opacity(expanded ? 0.45 : 0), radius: 24, y: 10)
                .overlay(alignment: .top) {
                    if expanded, let content = controller.content {
                        content
                            .padding(.top, g.contentTopPadding)
                            .frame(width: size.width, height: size.height, alignment: .top)
                            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                    }
                }
                .clipShape(IslandShape(flare: g.flare, bottomRadius: radius, style: g.style))
            Spacer(minLength: 0)
        }
        .frame(width: controller.canvas.width, height: controller.canvas.height, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(IslandController.spring, value: expanded)
        .animation(IslandController.spring, value: controller.expandedSize)
    }
}
