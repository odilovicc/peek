// Design system of the main window: soft off-white canvas, white cards with hairline borders,
// spring motion — modelled on modern web dashboards.

import SwiftUI

enum Theme {
    static let canvas = Color(red: 0.975, green: 0.977, blue: 0.984)
    static let sidebar = Color(red: 0.962, green: 0.964, blue: 0.972)
    static let card = Color.white
    static let border = Color.black.opacity(0.07)
    static let ink = Color(red: 0.07, green: 0.08, blue: 0.11)
    static let muted = Color(red: 0.42, green: 0.45, blue: 0.52)
    static let accent = Color(red: 0.16, green: 0.47, blue: 0.97)
    static let green = Color(red: 0.07, green: 0.68, blue: 0.40)
    static let amber = Color(red: 0.95, green: 0.68, blue: 0.08)
    static let red = Color(red: 0.91, green: 0.27, blue: 0.27)
    static let violet = Color(red: 0.42, green: 0.36, blue: 0.91)

    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)
}

struct Card<Content: View>: View {
    var title: String?
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                    if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.muted) }
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border))
        .shadow(color: .black.opacity(0.035), radius: 10, y: 4)
    }
}

/// Fade-and-rise entrance, staggered by `index`.
private struct Appear: ViewModifier {
    let index: Int
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .scaleEffect(shown ? 1 : 0.985, anchor: .top)
            .onAppear { withAnimation(Theme.spring.delay(Double(index) * 0.06)) { shown = true } }
    }
}

private struct HoverLift: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .offset(y: hovering ? -2 : 0)
            .shadow(color: .black.opacity(hovering ? 0.08 : 0), radius: 14, y: 8)
            .onHover { inside in withAnimation(Theme.spring) { hovering = inside } }
    }
}

extension View {
    func appear(_ index: Int) -> some View { modifier(Appear(index: index)) }
    func hoverLift() -> some View { modifier(HoverLift()) }
}

struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    var kind: Kind = .secondary
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .foregroundStyle(kind == .primary ? Color.white : kind == .destructive ? Theme.red : Theme.ink)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(kind == .primary ? Theme.ink : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(kind == .primary ? Color.clear : Theme.border))
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Theme.spring, value: configuration.isPressed)
    }
}

struct Tag: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(color)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(0.25)))
    }
}

/// Segmented control with a sliding selection pill.
struct Segmented<Value: Hashable>: View {
    let options: [(Value, String)]
    let selection: Value
    let select: (Value) -> Void
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                Button { select(value) } label: {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(value == selection ? Theme.ink : Theme.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if value == selection {
                                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card)
                                    .shadow(color: .black.opacity(0.10), radius: 4, y: 1)
                                    .matchedGeometryEffect(id: "selection", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.black.opacity(0.055)))
        .animation(Theme.spring, value: selection)
    }
}

/// Settings line: label + explanation on the left, control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                if let detail {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
    }
}
