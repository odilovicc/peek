import SwiftUI

struct OverviewPage: View {
    let model: SettingsModel
    let showActivity: () -> Void

    private var ready: Bool {
        model.core.vault.isUnlocked && model.core.isSetUp && model.cameraGranted && model.accessibilityGranted
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 5 ? "Доброй ночи" : hour < 12 ? "Доброе утро" : hour < 18 ? "Добрый день" : "Добрый вечер"
        let name = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return name.isEmpty ? "\(part)! 👋" : "\(part), \(name)! 👋"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(greeting).font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.ink).appear(0)
            HStack(alignment: .top, spacing: 16) {
                hero.hoverLift()
                VStack(spacing: 16) {
                    stat("Средний вход", model.stats.averageSeconds.map { String(format: "%.1f с", $0) } ?? "—", "timer", Theme.violet)
                    stat("Отклонено сегодня", "\(model.stats.rejectedToday)", "hand.raised.fill", Theme.red)
                }
                .frame(width: 210)
            }
            .appear(1)
            HStack(alignment: .top, spacing: 16) {
                Card(title: "Недавняя активность") {
                    ActivityList(items: Array(model.activity.filter { $0.kind != .session }.prefix(6)))
                    if !model.activity.isEmpty {
                        Button("Вся активность →", action: showActivity).buttonStyle(PillButtonStyle())
                    }
                }
                Card(title: "Состояние") {
                    tile("touchid", "Сессия Touch ID", model.sessionDetail, model.core.vault.isUnlocked,
                         model.core.vault.state == .missing ? nil : ("Открыть", { model.openSession() }))
                    tile("faceid", "Лицо и пароль", model.core.vault.state == .missing ? "Не настроены" : "Зашифрованы",
                         model.core.vault.state != .missing && (!model.core.vault.isUnlocked || model.core.isSetUp),
                         ("Настроить", { model.onSetup() }))
                    tile("camera.fill", "Камера", model.cameraGranted ? "Доступ есть" : "Нет доступа", model.cameraGranted,
                         ("Разрешить", { Task { await Permissions.requestCamera() } }))
                    tile("keyboard.fill", "Универсальный доступ", model.accessibilityGranted ? "Доступ есть" : "Нет доступа",
                         model.accessibilityGranted, ("Разрешить", { Permissions.requestAccessibility() }))
                }
                .frame(width: 300)
            }
            .appear(2)
        }
    }

    private var hero: some View {
        let tint = ready ? Theme.green : Theme.amber
        return VStack(alignment: .leading, spacing: 10) {
            Label(Date().formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru_RU"))), systemImage: "calendar")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.ink.opacity(0.85))
                .padding(.horizontal, 6)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    FaceGlyph(state: ready ? .idle : .failure, size: 44, color: Theme.ink)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ready ? "Peek готов" : "Нужно внимание").font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
                        Text(summary).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.ink)
                            .contentTransition(.numericText())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Divider()
                Label(ready ? "Мак откроется взглядом после следующей блокировки" : "Исправь отмеченные пункты в «Состоянии»",
                      systemImage: "lightbulb")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card.opacity(0.96)))
        }
        .padding(8).padding(.top, 6)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(LinearGradient(colors: [tint, tint.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .animation(Theme.spring, value: ready)
    }

    private var summary: String {
        let s = model.stats
        guard s.unlocksToday + s.promptsToday + s.rejectedToday > 0 else { return "Сегодня Peek ещё не понадобился." }
        return "Сегодня Peek открыл Мак \(times(s.unlocksToday)) и вписал пароль в системные окна \(times(s.promptsToday))."
    }

    private func times(_ n: Int) -> String {
        let form = (n % 10 >= 2 && n % 10 <= 4 && !(12...14).contains(n % 100)) ? "раза" : "раз"
        return "\(n) \(form)"
    }

    private func stat(_ title: String, _ value: String, _ icon: String, _ color: Color) -> some View {
        Card {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(color)
                .frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 9).fill(color.opacity(0.12)))
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: 24, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                Text(title).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .hoverLift()
    }

    private func tile(_ icon: String, _ title: String, _ detail: String, _ ok: Bool,
                      _ fix: (String, () -> Void)?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill((ok ? Theme.green : Theme.amber).gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            if !ok, let fix { Button(fix.0, action: fix.1).buttonStyle(PillButtonStyle()) }
        }
        .padding(10)
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.border))
        .hoverLift()
    }
}

/// Feed grouped by day, like a web activity log.
struct ActivityList: View {
    let items: [ActivityItem]

    private var groups: [(String, [ActivityItem])] {
        var result: [(String, [ActivityItem])] = []
        for item in items {
            let calendar = Calendar.current
            let label = calendar.isDateInToday(item.date) ? "Сегодня" : calendar.isDateInYesterday(item.date) ? "Вчера"
                : item.date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru_RU")))
            if result.last?.0 == label { result[result.count - 1].1.append(item) } else { result.append((label, [item])) }
        }
        return result
    }

    var body: some View {
        if items.isEmpty {
            Text("Пока пусто.").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(groups, id: \.0) { label, rows in
                HStack {
                    Text(label).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
                .padding(.vertical, 6)
                ForEach(rows) { row($0) }
            }
        }
    }

    private func row(_ item: ActivityItem) -> some View {
        let (icon, color): (String, Color) = switch item.kind {
        case .unlock: ("lock.open.fill", Theme.green)
        case .prompt: ("key.fill", Theme.accent)
        case .appUnlock: ("app.badge.checkmark.fill", Theme.accent)
        case .rejected: ("xmark", Theme.amber)
        case .spoof: ("exclamationmark.shield.fill", Theme.red)
        case .session: ("touchid", Theme.violet)
        case .setup: ("faceid", Theme.ink)
        }
        return HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Circle().fill(color))
            Text(item.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(item.detail).font(.system(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 8)
            Text(item.date, format: .dateTime.hour().minute())
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 34) }
    }
}
