// What the island shows on the lock screen.

import SwiftUI

struct LockIslandView: View {
    let coordinator: UnlockCoordinator
    @State private var shake: CGFloat = 0

    var body: some View {
        HStack(spacing: 12) {
            icon.frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(IslandPalette.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .offset(x: shake)
        .contentShape(Rectangle())
        .onHover { if $0 { coordinator.retry() } }
        .onTapGesture { coordinator.retry() }
        .onChange(of: coordinator.failureCount) { _, _ in playShake() }
        .animation(.easeInOut(duration: 0.2), value: coordinator.phase)
    }

    @ViewBuilder private var icon: some View {
        switch coordinator.phase {
        case .scanning:
            Image(systemName: "faceid").font(.system(size: 26, weight: .light))
                .symbolEffect(.pulse, options: .repeating)
        case .success:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 26))
                .foregroundStyle(IslandPalette.green)
                .symbolEffect(.bounce, value: coordinator.phase)
        case .failure:
            Image(systemName: "faceid").font(.system(size: 26, weight: .light)).foregroundStyle(.orange)
        case .notice:
            Image(systemName: "exclamationmark.circle").font(.system(size: 24)).foregroundStyle(.orange)
        case .armed, .hidden:
            Image(systemName: "faceid").font(.system(size: 26, weight: .light)).foregroundStyle(IslandPalette.secondary)
        }
    }

    private var title: String {
        switch coordinator.phase {
        case .hidden, .armed: return "Peek"
        case .scanning(let message): return message
        case .success: return "Привет!"
        case .failure(let message): return message
        case .notice(let message): return message
        }
    }

    private var subtitle: String? {
        switch coordinator.phase {
        case .armed: return "Наведи сюда, чтобы войти"
        case .failure: return "Наведи, чтобы повторить"
        default: return nil
        }
    }

    private func playShake() {
        let steps: [CGFloat] = [-10, 9, -7, 5, -3, 0]
        for (i, x) in steps.enumerated() {
            withAnimation(.easeInOut(duration: 0.06).delay(Double(i) * 0.06)) { shake = x }
        }
    }
}
