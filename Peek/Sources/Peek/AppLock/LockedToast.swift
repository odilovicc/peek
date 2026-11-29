import SwiftUI

/// Short island confirmation for lock shortcuts that have no window to cover.
struct LockedToast: View {
    var text = "Приложения заблокированы"
    var icon = "lock.fill"

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(IslandPalette.green)
            Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
