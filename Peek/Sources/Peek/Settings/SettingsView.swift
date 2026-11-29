import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case overview, face, unlock, security, general, journal, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Обзор"
        case .face: return "Лицо и пароль"
        case .unlock: return "Разблокировка"
        case .security: return "Безопасность"
        case .general: return "Основные"
        case .journal: return "Журнал"
        case .about: return "О программе"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .face: return "faceid"
        case .unlock: return "lock.open.fill"
        case .security: return "shield.lefthalf.filled"
        case .general: return "gearshape.fill"
        case .journal: return "list.bullet.rectangle"
        case .about: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .overview: return .blue
        case .face: return .green
        case .unlock: return .orange
        case .security: return .red
        case .general: return .gray
        case .journal: return .purple
        case .about: return .teal
        }
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    @State private var section: SettingsSection = .overview

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $section) { item in
                Label {
                    Text(item.title)
                } icon: {
                    Image(systemName: item.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(item.tint.gradient))
                }
                .padding(.vertical, 3)
                .tag(item)
            }
            .navigationSplitViewColumnWidth(210)
        } detail: {
            VStack(spacing: 0) {
                page
                if let message = model.message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(message.hasPrefix("❌") ? .red : .green)
                        .padding(.bottom, 12)
                }
            }
            .navigationTitle(section.title)
        }
        .frame(minWidth: 760, minHeight: 540)
        .onAppear { model.refresh() }
        .onChange(of: section) { _, _ in model.clearMessage(); model.refresh() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            model.refresh()
            if section == .journal { model.loadJournal() }
        }
    }

    @ViewBuilder private var page: some View {
        switch section {
        case .overview: OverviewPage(model: model)
        case .face: FacePage(model: model)
        case .unlock: UnlockPage(model: model)
        case .security: SecurityPage(model: model)
        case .general: GeneralPage(model: model)
        case .journal: JournalPage(model: model)
        case .about: AboutPage(model: model)
        }
    }
}

// MARK: - Shared pieces

private struct StatusRow: View {
    let title: String
    let ok: Bool
    let detail: String
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !ok, let actionTitle { Button(actionTitle, action: action) }
        }
    }
}

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary) }
}

// MARK: - Pages

private struct OverviewPage: View {
    let model: SettingsModel

    private var sessionDetail: String {
        if case .unlocked(let until) = model.core.vault.state, model.core.vault.isUnlocked {
            return "Открыта до \(until.formatted(date: .omitted, time: .shortened))"
        }
        return model.core.vault.state == .missing ? "Peek ещё не настроен" : "Закрыта — вход лицом не работает"
    }

    private var ready: Bool {
        model.core.vault.isUnlocked && model.core.isSetUp && model.cameraGranted && model.accessibilityGranted
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(systemName: "faceid").font(.system(size: 44, weight: .light))
                        .foregroundStyle(ready ? .green : .orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ready ? "Peek готов" : "Нужно внимание").font(.title2.weight(.semibold))
                        Hint(ready ? "Мак можно открыть взглядом." : "Исправь отмеченные пункты ниже.")
                    }
                }
                .padding(.vertical, 6)
            }
            Section("Состояние") {
                StatusRow(title: "Сессия Touch ID", ok: model.core.vault.isUnlocked, detail: sessionDetail,
                          actionTitle: model.core.vault.state == .missing ? nil : "Открыть") { model.openSession() }
                StatusRow(title: "Лицо и пароль", ok: model.core.vault.state != .missing && (!model.core.vault.isUnlocked || model.core.isSetUp),
                          detail: model.core.vault.state == .missing ? "Не настроены" : "Сохранены в зашифрованном виде",
                          actionTitle: "Настроить") { model.onSetup() }
                StatusRow(title: "Камера", ok: model.cameraGranted, detail: "Чтобы видеть лицо",
                          actionTitle: "Разрешить") { Task { await Permissions.requestCamera() } }
                StatusRow(title: "Универсальный доступ", ok: model.accessibilityGranted, detail: "Чтобы вводить пароль",
                          actionTitle: "Разрешить") { Permissions.requestAccessibility() }
            }
        }
        .formStyle(.grouped)
    }
}

private struct FacePage: View {
    let model: SettingsModel
    @State private var password = ""
    @State private var confirmingDelete = false

    var body: some View {
        Form {
            Section("Лицо") {
                if let face = model.identity {
                    LabeledContent("Отсканировано", value: face.samples.first?.capturedAt.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    LabeledContent("Снимков-эмбеддингов", value: "\(face.samples.count)")
                    Hint("Фотографии не сохраняются — только числовые векторы, зашифрованные.")
                } else {
                    Hint(model.core.vault.isUnlocked ? "Лицо не сохранено." : "Открой сессию, чтобы увидеть данные.")
                }
                HStack {
                    Button("Отсканировать заново…") { model.onSetup() }
                    if model.identity != nil {
                        Button("Удалить лицо", role: .destructive) { confirmingDelete = true }
                    }
                }
            }
            Section("Пароль от Мака") {
                LabeledContent("Статус", value: model.core.vault.isUnlocked ? (model.hasPassword ? "Сохранён" : "Не сохранён") : "Сессия закрыта")
                HStack {
                    SecureField("Новый пароль", text: $password)
                    Button("Сохранить") { model.changePassword(password); password = "" }
                        .disabled(password.isEmpty)
                }
                Hint("Нужно после смены пароля macOS. Пароль проверяется перед сохранением.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Удалить сохранённое лицо?", isPresented: $confirmingDelete) {
            Button("Удалить", role: .destructive) { model.deleteFace() }
        }
    }
}

private struct UnlockPage: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section("Экран блокировки") {
                Toggle("Сканировать при пробуждении", isOn: $model.scansOnWake)
                Hint("После сна, открытия крышки или заставки.")
                Toggle("Сканировать сразу после ручной блокировки", isOn: $model.scansOnManualLock)
                Hint("Если включить, Мак может тут же открыться, пока ты перед ним. Без этого — наведи курсор на остров.")
            }
            Section("Системные окна") {
                Toggle("Заполнять окна «введите пароль»", isOn: $model.systemPrompts)
                Hint("Окна администратора и связки ключей. Пароль вводится, только пока фокус в поле этого окна.")
            }
            Section("Сканирование") {
                Picker("Искать лицо не дольше", selection: $model.scanTimeout) {
                    ForEach([5.0, 8.0, 12.0, 20.0], id: \.self) { Text("\(Int($0)) с").tag($0) }
                }
                Toggle("Отклик тачпада", isOn: $model.haptics)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SecurityPage: View {
    let model: SettingsModel
    @State private var confirmingReset = false

    var body: some View {
        Form {
            Section("Проверка живого лица") {
                Picker("Режим", selection: Binding(get: { model.liveness }, set: { model.setLiveness($0) })) {
                    ForEach(LivenessSetting.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Hint(model.liveness.explanation)
            }
            Section("Строгость распознавания") {
                Slider(value: Binding(get: { Double(model.threshold) }, set: { model.previewThreshold(Float(($0 * 100).rounded() / 100)) }),
                       in: Double(PeekSettings.thresholdRange.lowerBound)...Double(PeekSettings.thresholdRange.upperBound)) {
                    Text(String(format: "Порог %.2f", model.threshold)).monospacedDigit()
                } minimumValueLabel: { Text("мягче").font(.caption) } maximumValueLabel: { Text("строже").font(.caption) }
                onEditingChanged: { editing in if !editing { model.commitThreshold() } }
                Hint("Обычно твоё лицо даёт 0.70–0.90, чужое — ниже 0.40. По умолчанию 0.66.")
            }
            Section("Сессия Touch ID") {
                Picker("Длится", selection: Binding(get: { model.sessionHours }, set: { model.setSessionHours($0) })) {
                    ForEach([1, 4, 8, 24], id: \.self) { Text("\($0) ч").tag($0) }
                }
                Button("Закрыть сессию сейчас") { model.closeSession() }.disabled(!model.core.vault.isUnlocked)
                Hint("Пока сессия закрыта, Peek не может открыть Мак.")
            }
            Section {
                Button("Удалить все данные Peek…", role: .destructive) { confirmingReset = true }
                    .disabled(model.core.vault.state == .missing)
            }
            Section {
                Hint("Peek — удобство, а не защита уровня Face ID: у вебкамеры нет датчика глубины, видео с тобой может пройти. Ослабление любой настройки здесь требует Touch ID.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Удалить лицо и пароль из Peek?", isPresented: $confirmingReset) {
            Button("Удалить всё", role: .destructive) { model.resetEverything() }
        }
    }
}

private struct GeneralPage: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section("Запуск") {
                Toggle("Запускать при входе в систему", isOn: Binding(get: { model.loginEnabled }, set: { model.setLogin($0) }))
                    .disabled(!LoginItem.isInstalled)
                if !LoginItem.isInstalled { Hint("Доступно для копии в /Applications (scripts/install.sh).") }
            }
            Section("Камера") {
                Picker("Камера", selection: $model.cameraID) {
                    Text("Встроенная (по умолчанию)").tag("")
                    ForEach(model.cameras) { Text($0.name).tag($0.id) }
                }
                Hint("Порог и лицо настроены под камеру, которой сканировали. После смены камеры отсканируй лицо заново.")
            }
            Section("Инструменты") {
                Button("Диагностика камеры и распознавания…") { model.onDiagnostics() }
            }
        }
        .formStyle(.grouped)
    }
}

private struct JournalPage: View {
    let model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Hint("Последние события, новые сверху. Паролей и фото здесь нет.")
                Spacer()
                Button("Открыть файл") { model.revealJournal() }
            }
            List(Array(model.journal.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(color(for: line))
                    .textSelection(.enabled)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
        .padding(16)
        .onAppear { model.loadJournal() }
    }

    private func color(for line: String) -> Color {
        if line.contains("DENIED") || line.contains("NOT ") || line.contains("failed") { return .orange }
        if line.contains("ACCEPTED") || line.contains("MATCH ") { return .green }
        return .primary
    }
}

private struct AboutPage: View {
    let model: SettingsModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "faceid").font(.system(size: 72, weight: .thin)).foregroundStyle(.green)
            Text("Peek").font(.largeTitle.weight(.bold))
            Text("Версия \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")")
                .foregroundStyle(.secondary)
            Text("Разблокировка Мака взглядом. Всё обрабатывается на этом компьютере.")
            Divider().padding(.horizontal, 80)
            Text("Части кода — Glance (MIT, Jonathan Zhou) и SkyLightWindow (MIT, Lakr233).\nМодель ArcFace — InsightFace, только для некоммерческого использования.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
