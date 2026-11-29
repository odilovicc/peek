// The unlock card of a locked app. Pure presentation (no coordinator), with a fixed size so
// nothing jumps or wraps between states.

import AppKit
import SwiftUI

struct LockCard: View {
    static let size = CGSize(width: 360, height: 470)
    private static let contentWidth: CGFloat = 296

    let name: String
    let icon: NSImage
    let phase: AppLockCoordinator.Phase
    let attemptsLeft: Int
    /// Opaque background when the card floats on its own (camera screen).
    var solid = false
    var unlock: () -> Void = {}
    var touchID: () -> Void = {}
    var hide: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: icon).resizable().frame(width: 68, height: 68)
            Text(name)
                .font(.system(size: 20, weight: .bold))
                .lineLimit(1).truncationMode(.middle)
                .padding(.top, 14)
            Text("Приложение защищено Peek")
                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.55))
                .padding(.top, 3)
            FaceGlyph(state: glyph, size: 52)
                .frame(height: 92)
                .padding(.top, 6)
            status
                .multilineTextAlignment(.center)
                .frame(height: 52)
            Spacer(minLength: 12)
            buttons
        }
        .foregroundStyle(.white)
        .padding(.horizontal, (Self.size.width - Self.contentWidth) / 2)
        .padding(.vertical, 30)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.black.opacity(solid ? 0.94 : 0.78)))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
    }

    private var glyph: FaceGlyph.State {
        switch phase {
        case .scanning: return .scanning
        case .success: return .success
        case .failed, .lockedOut: return .failure
        case .needsTouchID, .armed: return .idle
        }
    }

    @ViewBuilder private var status: some View {
        switch phase {
        case .armed:
            title("Заблокировано вручную")
        case .scanning(let hint):
            title(hint)
        case .success:
            title("Открыто").foregroundStyle(IslandPalette.green)
        case .failed(let message):
            VStack(spacing: 8) {
                title(message).foregroundStyle(.orange)
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill(i < attemptsLeft ? Color.white.opacity(0.8) : Color.red).frame(width: 7, height: 7)
                    }
                }
                .help("Осталось попыток")
            }
        case .needsTouchID(let reason):
            Text(reason).font(.system(size: 13)).foregroundStyle(.orange).lineLimit(2)
        case .lockedOut(let until):
            VStack(spacing: 4) {
                Text("3 неудачные попытки").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.55))
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("Ещё \(max(Int(until.timeIntervalSince(context.date).rounded(.up)), 0)) с")
                        .font(.system(size: 18, weight: .bold)).monospacedDigit().foregroundStyle(.red)
                }
            }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.85)
    }

    // MARK: Buttons — one wide primary action, two equal secondary ones below

    private var primary: (String, () -> Void)? {
        switch phase {
        case .armed: return ("Разблокировать", unlock)
        case .failed: return ("Повторить", unlock)
        case .needsTouchID: return ("Открыть по Touch ID", touchID)
        case .scanning, .success, .lockedOut: return nil
        }
    }

    private var offersTouchID: Bool {
        switch phase {
        case .lockedOut, .needsTouchID: return false
        default: return true
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            if let primary {
                Button(primary.0, action: primary.1).buttonStyle(LockButtonStyle(prominent: true))
            } else {
                Color.clear.frame(height: LockButtonStyle.height)   // keeps the rows below in place
            }
            HStack(spacing: 10) {
                if offersTouchID {
                    Button(action: touchID) { Label("Touch ID", systemImage: "touchid") }
                        .buttonStyle(LockButtonStyle(prominent: false))
                }
                Button(action: hide) { Label("Скрыть", systemImage: "eye.slash") }
                    .buttonStyle(LockButtonStyle(prominent: false))
            }
        }
        .frame(width: Self.contentWidth)
    }
}

/// Full-width capsule of one fixed height; labels never wrap.
struct LockButtonStyle: ButtonStyle {
    static let height: CGFloat = 40
    var prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(Capsule().fill(prominent ? Color.white : Color.white.opacity(0.13)))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
