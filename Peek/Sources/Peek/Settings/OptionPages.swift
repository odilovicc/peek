import SwiftUI

struct FacePage: View {
    let model: SettingsModel
    @State private var password = ""
    @State private var confirmingDelete = false

    var body: some View {
        VStack(spacing: 16) {
            PageTitle(title: "Лицо и пароль", subtitle: "Что Peek знает о тебе — всё зашифровано под Touch ID.").appear(0)
            Card(title: "Лицо", subtitle: "Фотографии не сохраняются — только числовые векторы.") {
                if let face = model.identity {
                    HStack(spacing: 14) {
                        FaceGlyph(state: .success, size: 46)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Лицо отсканировано").font(.system(size: 14, weight: .semibold))
                            Text("\(face.samples.first?.capturedAt.formatted(date: .abbreviated, time: .shortened) ?? "—") · \(face.samples.count) векторов")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Tag(text: "Активно", color: Theme.green)
                    }
                } else {
                    Text(model.core.vault.isUnlocked ? "Лицо не сохранено." : "Открой сессию, чтобы увидеть данные.")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                }
                HStack {
                    Button("Отсканировать заново") { model.onSetup() }.buttonStyle(PillButtonStyle(kind: .primary))
                    if model.identity != nil {
                        Button("Удалить лицо") { confirmingDelete = true }.buttonStyle(PillButtonStyle(kind: .destructive))
                    }
                }
            }
            .appear(1)
            Card(title: "Пароль от Мака", subtitle: "Обнови после смены пароля macOS. Проверяется перед сохранением.") {
                HStack(spacing: 10) {
                    SecureField("Новый пароль", text: $password)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 12).frame(height: 34)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
                        .onSubmit(save)
                    Button("Сохранить", action: save).buttonStyle(PillButtonStyle(kind: .primary)).disabled(password.isEmpty)
                }
                Tag(text: model.core.vault.isUnlocked ? (model.hasPassword ? "Пароль сохранён" : "Не сохранён") : "Сессия закрыта",
                    color: model.hasPassword ? Theme.green : Theme.amber)
            }
            .appear(2)
        }
        .confirmationDialog("Удалить сохранённое лицо?", isPresented: $confirmingDelete) {
            Button("Удалить", role: .destructive) { model.deleteFace() }
        }
    }

    private func save() {
        guard !password.isEmpty else { return }
        model.changePassword(password)
        password = ""
    }
}

struct Switch: View {
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn.animation(Theme.spring)).toggleStyle(.switch).labelsHidden().tint(Theme.green)
    }
}

struct UnlockPage: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(spacing: 16) {
            PageTitle(title: "Разблокировка", subtitle: "Когда Peek включает камеру.").appear(0)
            Card(title: "Экран блокировки") {
                SettingRow(title: "Сканировать при пробуждении", detail: "После сна, открытия крышки или заставки.") {
                    Switch(isOn: $model.scansOnWake)
                }
                Divider()
                SettingRow(title: "Сканировать при касании", detail: "Клавиша или тачпад на экране блокировки. Первые 4 секунды после блокировки не считаются. Так в кадр попадает и чужой.") {
                    Switch(isOn: $model.scansOnTouch)
                }
                Divider()
                SettingRow(title: "Сканировать сразу после ручной блокировки",
                           detail: "Мак может тут же открыться, пока ты перед ним. Без этого — наведи курсор на остров.") {
                    Switch(isOn: $model.scansOnManualLock)
                }
            }
            .appear(1)
            Card(title: "Системные окна") {
                SettingRow(title: "Заполнять окна «введите пароль»",
                           detail: "Администратор и связка ключей. Только пока фокус в поле этого окна.") {
                    Switch(isOn: $model.systemPrompts)
                }
            }
            .appear(2)
            Card(title: "Сканирование") {
                SettingRow(title: "Искать лицо не дольше") {
                    Segmented(options: [(5.0, "5 с"), (8.0, "8 с"), (12.0, "12 с"), (20.0, "20 с")],
                              selection: model.scanTimeout) { model.scanTimeout = $0 }
                        .frame(width: 250)
                }
                Divider()
                SettingRow(title: "Отклик тачпада", detail: "Лёгкая вибрация при сканировании.") { Switch(isOn: $model.haptics) }
            }
            .appear(3)
        }
    }
}

struct AppsPage: View {
    let model: SettingsModel

    var body: some View {
        VStack(spacing: 16) {
            HStack(alignment: .bottom) {
                PageTitle(title: "Приложения", subtitle: "Открываются только по лицу. 3 чужие попытки — блокировка на минуту.")
                Button { model.onLockApps() } label: { Label("Заблокировать", systemImage: "lock.fill") }
                    .buttonStyle(PillButtonStyle())
                    .disabled(model.protectedApps.isEmpty)
                    .help("Также: значок замка в меню-баре и \(model.shortcuts[.lockAll]?.display ?? "")")
                Button { model.addApps() } label: { Label("Добавить", systemImage: "plus") }
                    .buttonStyle(PillButtonStyle(kind: .primary))
            }
            .appear(0)
            Card {
                if model.protectedApps.isEmpty {
                    VStack(spacing: 10) {
                        FaceGlyph(state: .idle, size: 48, color: Theme.ink)
                        Text("Пока ничего не защищено").font(.system(size: 13, weight: .semibold))
                        Text("Добавь, например, мессенджер или почту.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                } else {
                    VStack(spacing: 0) {
                        ForEach(model.protectedApps) { app in
                            HStack(spacing: 12) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 34, height: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                                    Text(app.bundleID).font(.system(size: 11)).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Text("Строгий режим").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                                Toggle("", isOn: Binding(get: { app.fullCover }, set: { model.setFullCover(app, $0) }))
                                    .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(Theme.green)
                                    .help("Закрывать полностью: окна и меню приложения")
                                Button { model.removeApp(app) } label: { Image(systemName: "trash") }
                                    .buttonStyle(PillButtonStyle(kind: .destructive)).help("Снять защиту (Touch ID)")
                            }
                            .padding(.vertical, 10)
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                            if app.id != model.protectedApps.last?.id { Divider() }
                        }
                    }
                }
            }
            .appear(1)
            Card(title: "Горячие клавиши", subtitle: "Работают из любого приложения. Нажми на сочетание, чтобы изменить; Esc — отмена.") {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    SettingRow(title: action.title) { ShortcutRecorder(model: model, action: action) }
                    if action != ShortcutAction.allCases.last { Divider() }
                }
            }
            .appear(2)
            Card(title: "Повторный запрос") {
                SettingRow(title: "Спрашивать снова после паузы", detail: "Блокировка экрана всегда сбрасывает доступ.") {
                    Segmented(options: [(1, "1 мин"), (5, "5 мин"), (15, "15 мин")],
                              selection: model.relockMinutes) { model.setRelockMinutes($0) }
                        .frame(width: 220)
                }
            }
            .appear(2)
            Text("Обычный режим размывает окна. Строгий — закрывает их сплошь и блокирует меню приложения; меню Apple, часы и значки справа остаются доступны.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.muted).appear(3)
            Text("Это защита от тех, кто сел за твой разблокированный Мак. Тот, кто умеет закрыть Peek через «Мониторинг системы» или терминал, её обойдёт.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.muted).appear(3)
        }
    }
}

struct SecurityPage: View {
    let model: SettingsModel
    @State private var confirmingReset = false

    var body: some View {
        VStack(spacing: 16) {
            PageTitle(title: "Безопасность", subtitle: "Ослабить защиту можно только с Touch ID.").appear(0)
            Card(title: "Проверка живого лица") {
                Segmented(options: LivenessSetting.allCases.map { ($0, $0.title) }, selection: model.liveness) { model.setLiveness($0) }
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: model.liveness == .heavy ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.liveness == .heavy ? Theme.green : Theme.amber)
                    Text(model.liveness.explanation).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                .animation(Theme.spring, value: model.liveness)
            }
            .appear(1)
            Card(title: "Строгость распознавания", subtitle: "Твоё лицо обычно даёт 0.70–0.90, чужое — ниже 0.40. По умолчанию 0.66.") {
                HStack(spacing: 12) {
                    Text("мягче").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                    Slider(value: Binding(get: { Double(model.threshold) },
                                          set: { model.previewThreshold(Float(($0 * 100).rounded() / 100)) }),
                           in: Double(PeekSettings.thresholdRange.lowerBound)...Double(PeekSettings.thresholdRange.upperBound),
                           onEditingChanged: { editing in if !editing { model.commitThreshold() } })
                    Text("строже").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                    Text(String(format: "%.2f", model.threshold))
                        .font(.system(size: 14, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                        .frame(width: 42)
                }
            }
            .appear(2)
            Card(title: "Сессия Touch ID", subtitle: "Пока сессия закрыта, Peek не может открыть Мак.") {
                SettingRow(title: "Длительность") {
                    Segmented(options: [(1, "1 ч"), (4, "4 ч"), (8, "8 ч"), (24, "24 ч")],
                              selection: model.sessionHours) { model.setSessionHours($0) }
                        .frame(width: 250)
                }
                Button("Закрыть сессию сейчас") { model.closeSession() }
                    .buttonStyle(PillButtonStyle()).disabled(!model.core.vault.isUnlocked)
            }
            .appear(3)
            Card(title: "Удаление данных", subtitle: "Лицо и пароль будут стёрты из Peek. Отменить нельзя.") {
                Button("Удалить все данные…") { confirmingReset = true }
                    .buttonStyle(PillButtonStyle(kind: .destructive)).disabled(model.core.vault.state == .missing)
            }
            .appear(4)
            Text("Peek — удобство, а не защита уровня Face ID: у вебкамеры нет датчика глубины, видео с тобой может пройти.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.muted).appear(5)
        }
        .confirmationDialog("Удалить лицо и пароль из Peek?", isPresented: $confirmingReset) {
            Button("Удалить всё", role: .destructive) { model.resetEverything() }
        }
    }
}

struct GeneralPage: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(spacing: 16) {
            PageTitle(title: "Основные", subtitle: "Запуск и камера.").appear(0)
            Card(title: "Запуск") {
                SettingRow(title: "Запускать при входе в систему",
                           detail: LoginItem.isInstalled ? nil : "Доступно для копии в /Applications.") {
                    Switch(isOn: Binding(get: { model.loginEnabled }, set: { model.setLogin($0) }))
                        .disabled(!LoginItem.isInstalled)
                }
            }
            .appear(1)
            Card(title: "Камера") {
                SettingRow(title: "Источник видео", detail: "После смены камеры отсканируй лицо заново.") {
                    Picker("", selection: $model.cameraID) {
                        Text("Встроенная (по умолчанию)").tag("")
                        ForEach(model.cameras) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().frame(width: 260)
                }
                Divider()
                SettingRow(title: "Диагностика", detail: "Живое видео со всеми значениями распознавания.") {
                    Button("Открыть") { model.onDiagnostics() }.buttonStyle(PillButtonStyle())
                }
            }
            .appear(2)
        }
    }
}

struct ActivityPage: View {
    let model: SettingsModel
    @State private var raw = false
    @State private var period = ActivityPeriod.today
    @State private var category = ActivityCategory.everything
    @State private var page = 0

    /// Rows per page and the fixed height of the list, so the page itself never needs scrolling.
    private static let pageSize = 8
    private static let listHeight: CGFloat = 384

    var body: some View {
        VStack(spacing: 16) {
            HStack(alignment: .bottom) {
                PageTitle(title: "Активность", subtitle: "Паролей и фотографий здесь нет.")
                Segmented(options: [(false, "Лента"), (true, "Журнал")], selection: raw) { value in
                    withAnimation(Theme.spring) { raw = value }
                }
                .frame(width: 170)
            }
            .appear(0)
            Card {
                if raw { journal } else { feed }
            }
            .appear(1)
        }
    }

    @ViewBuilder private var feed: some View {
        let items = Activity.filter(model.activity, period: period, category: category)
        let pages = Activity.pageCount(items.count, size: Self.pageSize)
        let current = min(page, pages - 1)

        HStack(spacing: 12) {
            Segmented(options: ActivityPeriod.allCases.map { ($0, $0.title) }, selection: period) { period = $0; page = 0 }
                .frame(width: 250)
            Spacer()
            Segmented(options: ActivityCategory.allCases.map { ($0, $0.title) }, selection: category) { category = $0; page = 0 }
                .frame(width: 230)
        }
        // Fixed height; it only scrolls in the rare case of many day headers on one page.
        ScrollView {
            ActivityList(items: Activity.page(items, current, size: Self.pageSize))
                .animation(Theme.spring, value: current)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: Self.listHeight)
        HStack(spacing: 10) {
            Text("Всего: \(items.count)").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            Spacer()
            Button { page = current - 1 } label: { Image(systemName: "chevron.left") }
                .buttonStyle(PillButtonStyle()).disabled(current == 0)
            Text("\(current + 1) из \(pages)")
                .font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                .frame(minWidth: 64)
            Button { page = current + 1 } label: { Image(systemName: "chevron.right") }
                .buttonStyle(PillButtonStyle()).disabled(current >= pages - 1)
        }
    }

    @ViewBuilder private var journal: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(Array(model.journal.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(height: Self.listHeight + 46)
        HStack {
            Text("Последние \(model.journal.count) строк").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            Spacer()
            Button("Открыть файл") { model.revealJournal() }.buttonStyle(PillButtonStyle())
        }
    }
}

struct AboutPage: View {
    var body: some View {
        Card {
            VStack(spacing: 12) {
                BrandMark(size: 112)
                Text("Peek").font(.system(size: 28, weight: .bold))
                Tag(text: "Версия \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")",
                    color: Theme.accent)
                Text("Разблокировка Мака взглядом. Всё обрабатывается на этом компьютере.")
                    .font(.system(size: 13))
                Text("Части кода — Glance (MIT, Jonathan Zhou) и SkyLightWindow (MIT, Lakr233).\nМодель ArcFace — InsightFace, только для некоммерческого использования.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
        .appear(0)
        .padding(.top, 8)
    }
}
