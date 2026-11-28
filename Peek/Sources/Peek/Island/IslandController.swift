// Owns the transparent full-width panel pinned to the top of the screen and the island's
// expand/collapse lifecycle. Content (onboarding now, lock-screen scanner later) plugs in as a view.

import AppKit
import SwiftUI

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }   // the password field needs keyboard focus
    override var canBecomeMain: Bool { false }
    /// Let the panel sit over the menu bar / notch instead of being pushed below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
@Observable
final class IslandController {
    /// Largest island the panel must fit, plus room for the shadow.
    static let canvas = CGSize(width: 620, height: 520)
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.78)

    private(set) var geometry = NotchGeometry.preferred()
    private(set) var isExpanded = false
    private(set) var content: AnyView?
    /// Size of the island body while expanded; content updates it as its steps change.
    var expandedSize = CGSize(width: 360, height: 180)

    private var panel: IslandPanel?
    private var dismissTask: Task<Void, Never>?

    var currentSize: CGSize { isExpanded ? expandedSize : geometry.restingSize }

    func present<Content: View>(_ view: Content, size: CGSize) {
        dismissTask?.cancel()
        geometry = NotchGeometry.preferred()
        content = AnyView(view)
        expandedSize = size
        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.orderFrontRegardless()
        panel.makeKey()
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
            guard let self, !Task.isCancelled else { return }
            self.panel?.orderOut(nil)
            self.content = nil
        }
    }

    private func position(_ panel: NSPanel) {
        let screen = geometry.screen.frame
        let origin = NSPoint(x: screen.midX - Self.canvas.width / 2,
                             y: screen.maxY - geometry.topInset - Self.canvas.height)
        panel.setFrame(NSRect(origin: origin, size: Self.canvas), display: true)
    }

    private func makePanel() -> IslandPanel {
        let panel = IslandPanel(contentRect: NSRect(origin: .zero, size: Self.canvas),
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
}

struct IslandView: View {
    let controller: IslandController

    var body: some View {
        let g = controller.geometry
        let size = controller.currentSize
        let expanded = controller.isExpanded
        VStack(spacing: 0) {
            IslandShape(flare: g.flare, bottomRadius: expanded ? 34 : (g.style == .notch ? 10 : 16), style: g.style)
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
                .clipShape(IslandShape(flare: g.flare, bottomRadius: expanded ? 34 : 10, style: g.style))
            Spacer(minLength: 0)
        }
        .frame(width: IslandController.canvas.width, height: IslandController.canvas.height, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(IslandController.spring, value: expanded)
        .animation(IslandController.spring, value: controller.expandedSize)
    }
}
