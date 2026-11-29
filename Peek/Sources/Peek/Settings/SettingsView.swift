// Main window: custom sidebar with quick search + card-based pages.

import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case overview, face, unlock, apps, alerts, security, general, journal, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Обзор"
        case .face: return "Лицо и пароль"
        case .unlock: return "Разблокировка"
        case .apps: return "Приложения"
        case .alerts: return "Тревоги"
        case .security: return "Безопасность"
        case .general: return "Основные"
        case .journal: return "Активность"
        case .about: return "О программе"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .face: return "faceid"
        case .unlock: return "lock.open"
        case .apps: return "lock.square.stack"
        case .alerts: return "bell.badge"
        case .security: return "shield"
        case .general: return "gearshape"
        case .journal: return "waveform.path.ecg"
        case .about: return "info.circle"
        }
    }

    /// Words the quick search matches, besides the title.
    var keywords: String {
        switch self {
        case .overview: return "статус готов статистика главная"
        case .face: return "сканировать удалить пароль онбординг"
        case .unlock: return "пробуждение блокировка системные окна тачпад вибрация таймаут"
        case .apps: return "защита приложений блокировка telegram попытки"
        case .alerts: return "telegram оповещения фото чужой попытки незнакомец"
        case .security: return "liveness живое фото порог сессия touch id сброс"
        case .general: return "автозапуск вход камера диагностика"
        case .journal: return "журнал лог события история"
        case .about: return "версия лицензии"
        }
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    @State private var section: SettingsSection = .overview
    @State private var query = ""
    @FocusState private var searching: Bool
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 232)
            Rectangle().fill(Theme.border).frame(width: 1)
            VStack(spacing: 0) {
                topBar
                ScrollViewReader { scroller in
                ScrollView {
                    Color.clear.frame(height: 0).id("top")
                    page
                        .padding(.horizontal, 28).padding(.bottom, 28)
                        .frame(maxWidth: 880)
                        .frame(maxWidth: .infinity)
                        .id(section)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .opacity))
                }
                .defaultScrollAnchor(.top)
                .onChange(of: section) { _, _ in scroller.scrollTo("top", anchor: .top) }
                .onAppear { DispatchQueue.main.async { scroller.scrollTo("top", anchor: .top) } }
                }
            }
            .background(Theme.canvas)
        }
        .overlay(alignment: .bottom) { toast }
        .frame(minWidth: 940, minHeight: 640)
        .preferredColorScheme(.light)
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .tint(Theme.accent)
        .ignoresSafeArea()
        .onAppear {
            model.refresh()
            model.loadJournal()
            // Don't let the search field grab focus when the window opens.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
        .onChange(of: section) { old, new in
            model.clearMessage()
            model.refresh()
            model.loadJournal()
            if old == .journal || new == .journal { model.markActivitySeen() }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            model.refresh()
            model.loadJournal()
        }
    }

    private func go(_ next: SettingsSection) {
        withAnimation(Theme.spring) { section = next }
        query = ""
        searching = false
    }

    // MARK: Sidebar

    private var results: [SettingsSection] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return SettingsSection.allCases }
        return SettingsSection.allCases.filter { ($0.title + " " + $0.keywords).lowercased().contains(q) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                BrandMark(size: 34)
                Text("Peek").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink)
                Spacer()
            }
            .padding(.top, 38).padding(.bottom, 14).padding(.horizontal, 6)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Быстрый поиск", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onSubmit { if let first = results.first { go(first) } }
                Tag(text: "⌘K", color: Theme.muted)
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 10).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(searching ? Theme.accent.opacity(0.6) : Theme.border))
            .background(Button("") { searching = true }.keyboardShortcut("k").opacity(0))
            .padding(.bottom, 10)

            ForEach(results) { item in navRow(item) }
            Spacer()
            sessionCard
        }
        .padding(12)
        .background(Theme.sidebar)
    }

    private func navRow(_ item: SettingsSection) -> some View {
        let selected = item == section
        let unseen = Activity.unseenRefusals(model.activity, seenAt: model.activitySeenAt)
        return Button { go(item) } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon).frame(width: 18)
                Text(item.title)
                Spacer()
                if item == .journal, unseen > 0 {
                    Text(unseen > 9 ? "9+" : "\(unseen)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.card))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border))
                }
            }
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? Theme.ink : Theme.muted)
            .padding(.horizontal, 10).frame(height: 34)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.055))
                        .matchedGeometryEffect(id: "nav", in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var sessionCard: some View {
        let open = model.core.vault.isUnlocked
        return HStack(spacing: 10) {
            Circle().fill(open ? Theme.green : Theme.amber).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(open ? "Сессия открыта" : "Сессия закрыта").font(.system(size: 12, weight: .semibold))
                Text(model.sessionDetail).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            Spacer()
            if model.core.vault.state != .missing {
                Button { open ? model.closeSession() : model.openSession() } label: {
                    Image(systemName: open ? "lock" : "touchid")
                }
                .buttonStyle(PillButtonStyle())
                .help(open ? "Закрыть сессию" : "Открыть по Touch ID")
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Text(section.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
            Spacer()
            Button { model.onDiagnostics() } label: { Image(systemName: "camera.viewfinder") }
                .buttonStyle(PillButtonStyle()).help("Диагностика камеры")
            Button { model.onSetup() } label: { Label("Сканировать лицо", systemImage: "faceid") }
                .buttonStyle(PillButtonStyle(kind: .primary))
        }
        .padding(.horizontal, 28).frame(height: 64).padding(.top, 4)
    }

    @ViewBuilder private var toast: some View {
        if let message = model.message {
            Text(message)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(message.hasPrefix("❌") ? Theme.red : Theme.ink))
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: message) {
                    try? await Task.sleep(for: .seconds(3.5))
                    withAnimation(Theme.spring) { model.clearMessage() }
                }
        }
    }

    @ViewBuilder private var page: some View {
        switch section {
        case .overview: OverviewPage(model: model, showActivity: { go(.journal) })
        case .face: FacePage(model: model)
        case .unlock: UnlockPage(model: model)
        case .apps: AppsPage(model: model)
        case .alerts: AlertsPage(model: model)
        case .security: SecurityPage(model: model)
        case .general: GeneralPage(model: model)
        case .journal: ActivityPage(model: model)
        case .about: AboutPage()
        }
    }
}

struct PageTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.ink)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }
}
