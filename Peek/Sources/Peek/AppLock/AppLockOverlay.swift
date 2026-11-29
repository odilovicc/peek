// The cover of a locked app: a blur over each of its windows, the largest with the unlock controls.

import AppKit
import Observation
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

/// Blurs only the locked app's windows (the rest of the screen stays usable) and follows them as
/// they appear, move or resize. The unlock card goes where the camera is: on the largest window
/// if that window is on the camera's screen, otherwise as its own card on that screen, so you see
/// the scan while looking at the camera.
@MainActor
final class AppLockOverlay {
    private struct Cover {
        let panel: LockPanel
        let state: CoverState
    }

    private var covers: [CGWindowID: Cover] = [:]
    private var primaryID: CGWindowID?
    private var pid: pid_t = 0
    private var fullCover = false
    /// Strict mode: panels over the app's menus in the menu bar.
    private var menuCovers: [LockPanel] = []
    private var menuFrames: [NSRect] = []
    private var ticksUntilMenuRefresh = 0
    /// Stand-alone card on the camera's screen (app is on another monitor).
    private var remoteCard: LockPanel?
    /// The built-in display when the built-in camera is in use; nil when that can't be told.
    private var cameraScreen: NSScreen? {
        guard usesBuiltInCamera else { return nil }
        return NSScreen.screens.first { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            return number.map { CGDisplayIsBuiltin($0) != 0 } ?? false
        }
    }
    private var usesBuiltInCamera = true
    private var timer: Timer?
    private let coordinator: AppLockCoordinator
    /// Key used for the stand-alone card when the app has no visible window yet.
    private static let placeholderID: CGWindowID = 0

    init(coordinator: AppLockCoordinator) { self.coordinator = coordinator }

    func show(pid: pid_t, fullCover: Bool) {
        self.pid = pid
        self.fullCover = fullCover
        usesBuiltInCamera = CameraManager.resolvedDevice()?.deviceType == .builtInWideAngleCamera
        sync()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// After a system dialog (Touch ID) closes, take the keyboard back.
    func refocus() {
        if let remoteCard {
            remoteCard.orderFrontRegardless()
            remoteCard.makeKey()
            return
        }
        guard let primaryID, let cover = covers[primaryID] else { return }
        cover.panel.orderFrontRegardless()
        cover.panel.makeKey()
    }

    func close() {
        timer?.invalidate()
        timer = nil
        let closing = covers.values.map(\.panel) + menuCovers + [remoteCard].compactMap { $0 }
        remoteCard = nil
        menuCovers = []
        menuFrames = []
        covers = [:]
        primaryID = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            closing.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            MainActor.assumeIsolated { closing.forEach { $0.orderOut(nil) } }
        })
    }

    // MARK: Window tracking

    /// Frames of the app's ordinary on-screen windows, in Cocoa coordinates.
    private func appWindows() -> [CGWindowID: NSRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let screenHeight = NSScreen.screens.first?.frame.height else { return [:] }
        var result: [CGWindowID: NSRect] = [:]
        for info in list {
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary),
                  bounds.width > 80, bounds.height > 60 else { continue }
            // CoreGraphics counts from the top of the primary screen, AppKit from its bottom.
            result[id] = NSRect(x: bounds.minX, y: screenHeight - bounds.maxY, width: bounds.width, height: bounds.height)
        }
        return result
    }

    // MARK: Menu bar (strict mode)

    /// Where the app's own menus are: from just after the Apple menu to the last menu. The Apple
    /// menu, the clock and status icons stay usable. Falls back to the whole bar if unknown.
    private func menuBarFrames() -> [NSRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.compactMap { screen -> NSRect? in
            let height = screen.frame.maxY - screen.visibleFrame.maxY
            guard height > 10 else { return nil }   // no menu bar here (full screen / hidden)
            let bar = NSRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
            guard screen == primary, let menus = appMenusRect() else { return bar }
            return NSRect(x: menus.minX, y: bar.minY, width: min(menus.width + 8, bar.maxX - menus.minX), height: height)
        }
    }

    /// Horizontal extent of the app's menus (CoreGraphics x matches AppKit x), via Accessibility.
    private func appMenusRect() -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let bar = attribute(app, kAXMenuBarAttribute),
              let items = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement], items.count > 1 else { return nil }
        let rects = items.dropFirst().compactMap { item -> CGRect? in
            guard let p = attribute(item, kAXPositionAttribute), let s = attribute(item, kAXSizeAttribute) else { return nil }
            var point = CGPoint.zero, size = CGSize.zero
            AXValueGetValue(p as! AXValue, .cgPoint, &point)
            AXValueGetValue(s as! AXValue, .cgSize, &size)
            return size.width > 0 ? CGRect(origin: point, size: size) : nil
        }
        guard let first = rects.first else { return nil }
        return rects.dropFirst().reduce(first) { $0.union($1) }
    }

    private func syncMenuCovers() {
        guard fullCover else { return }
        ticksUntilMenuRefresh -= 1
        guard ticksUntilMenuRefresh < 0 else { return }
        ticksUntilMenuRefresh = 15   // twice a second is plenty and keeps AX traffic low
        let frames = menuBarFrames()
        guard frames != menuFrames else { return }
        menuFrames = frames
        menuCovers.forEach { $0.orderOut(nil) }
        menuCovers = frames.map { frame in
            let panel = LockPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovable = false
            panel.hidesOnDeactivate = false
            panel.onEscape = { [weak coordinator] in coordinator?.hideApp() }
            let host = NSHostingView(rootView: MenuCoverView())
            host.sizingOptions = []
            panel.contentView = host
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            return panel
        }
    }

    private func sync() {
        syncMenuCovers()
        var windows = appWindows()
        if windows.isEmpty, let screen = NSScreen.main {
            let size = NSSize(width: 420, height: 480)
            windows[Self.placeholderID] = NSRect(x: screen.frame.midX - size.width / 2,
                                                 y: screen.frame.midY - size.height / 2,
                                                 width: size.width, height: size.height)
        }

        for (id, cover) in covers where windows[id] == nil {
            cover.panel.orderOut(nil)
            covers[id] = nil
        }
        for (id, frame) in windows {
            if let cover = covers[id] {
                if cover.panel.frame != frame { cover.panel.setFrame(frame, display: true) }
            } else {
                covers[id] = makeCover(frame)
            }
        }

        let largest = windows.max { $0.value.width * $0.value.height < $1.value.width * $1.value.height }
        let remoteScreen: NSScreen? = cameraScreen.flatMap { camera in
            guard let frame = largest?.value else { return nil }
            let center = NSPoint(x: frame.midX, y: frame.midY)
            return camera.frame.contains(center) ? nil : camera
        }

        if let remoteScreen {
            showRemoteCard(on: remoteScreen)
            for cover in covers.values {
                cover.state.showsControls = false
                cover.state.pointsToCamera = true
            }
            primaryID = largest?.key
        } else {
            let hadRemote = remoteCard != nil
            remoteCard?.orderOut(nil)
            remoteCard = nil
            for cover in covers.values { cover.state.pointsToCamera = false }
            if hadRemote || largest?.key != primaryID || covers.values.allSatisfy({ !$0.state.showsControls }) {
                primaryID = largest?.key
                for (id, cover) in covers { cover.state.showsControls = id == largest?.key }
                refocus()
            }
        }
    }

    private func showRemoteCard(on screen: NSScreen) {
        let size = NSSize(width: 420, height: 480)
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2,
                           width: size.width, height: size.height)
        if let remoteCard {
            if remoteCard.frame != frame { remoteCard.setFrame(frame, display: true) }
            return
        }
        let panel = LockPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.onEscape = { [weak coordinator] in coordinator?.hideApp() }
        panel.onReturn = { [weak coordinator] in coordinator?.startScan() }
        let state = CoverState()
        state.showsControls = true
        state.standalone = true
        let host = NSHostingView(rootView: AppLockView(coordinator: coordinator, cover: state))
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(frame, display: true)
        remoteCard = panel
        EventLog.log("applock", "card shown on camera screen \(screen.localizedName)")
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func makeCover(_ frame: NSRect) -> Cover {
        let panel = LockPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.onEscape = { [weak coordinator] in coordinator?.hideApp() }
        panel.onReturn = { [weak coordinator] in coordinator?.startScan() }

        // Behind-window vibrancy blurs the app itself; the mask follows the window's rounded corners.
        let blur = NSVisualEffectView()
        blur.blendingMode = .behindWindow
        blur.material = .fullScreenUI
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.maskImage = Self.roundedMask(radius: 11)

        let state = CoverState()
        state.opaque = fullCover
        let host = NSHostingView(rootView: AppLockView(coordinator: coordinator, cover: state))
        host.sizingOptions = []   // the panel follows the app window, never the content
        host.frame = blur.bounds
        host.autoresizingMask = [.width, .height]
        blur.addSubview(host)
        panel.contentView = blur
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        return Cover(panel: panel, state: state)
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

@MainActor
@Observable
final class CoverState {
    var showsControls = false
    /// Strict mode: nothing of the app shows through.
    var opaque = false
    /// The card lives on another screen; say so on the covered window.
    var pointsToCamera = false
    /// This view is the card on the camera's screen, with no window behind it.
    var standalone = false
}

private struct MenuCoverView: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill")
            Text("Меню заблокировано Peek")
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(.white.opacity(0.75))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.07, green: 0.08, blue: 0.11))
        .ignoresSafeArea()
    }
}

struct AppLockView: View {
    let coordinator: AppLockCoordinator
    let cover: CoverState
    @State private var shake: CGFloat = 0
    @State private var shown = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if cover.standalone {
                    Color.clear
                } else if cover.opaque {
                    LinearGradient(colors: [Color(red: 0.09, green: 0.10, blue: 0.14), .black], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                } else {
                    Color.black.opacity(0.28)
                }
                if cover.pointsToCamera, let app = coordinator.current {
                    VStack(spacing: 10) {
                        Image(systemName: "lock.fill").font(.system(size: 26))
                        Text("\(app.name) заблокирован").font(.system(size: 15, weight: .bold))
                        Text("Посмотри в камеру MacBook — проверка на его экране")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .padding(22)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.72)))
                    .foregroundStyle(.white)
                    .padding(12)
                }
                if cover.showsControls, let app = coordinator.current {
                    card(app)
                        // Small windows get a scaled-down card instead of a clipped one.
                        .scaleEffect(min(1, (proxy.size.width - 20) / 380, (proxy.size.height - 20) / 430))
                        .offset(x: shake)
                        .scaleEffect(shown ? 1 : 0.94)
                        .opacity(shown ? 1 : 0)
                        .onAppear { withAnimation(Theme.spring) { shown = true } }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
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
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.black.opacity(cover.standalone ? 0.94 : 0.72)))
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
