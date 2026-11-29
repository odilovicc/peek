// "Тревоги": Telegram connection and the history of attempts by someone else.

import AppKit
import SwiftUI

struct AlertsPage: View {
    let model: SettingsModel
    @State private var token = ""
    @State private var editing = false
    @State private var confirmingClear = false

    private var alerts: AlertCenter { model.alerts }

    var body: some View {
        VStack(spacing: 16) {
            PageTitle(title: "Тревоги", subtitle: "Чужое лицо или подделка — фото в Telegram и в этот список.").appear(0)
            Card(title: "Telegram") { telegram }.appear(1)
            Card(title: "Попытки входа", subtitle: "Хранятся 7 дней в зашифрованном виде.") {
                if alerts.records.isEmpty {
                    Text("Никто чужой не пытался.").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                } else {
                    VStack(spacing: 0) {
                        ForEach(alerts.records.prefix(30)) { record in
                            AttemptRow(record: record, alerts: alerts, delivery: alerts.isConnected)
                            if record.id != alerts.records.prefix(30).last?.id { Divider() }
                        }
                    }
                    Button("Удалить историю…") { confirmingClear = true }.buttonStyle(PillButtonStyle(kind: .destructive))
                }
            }
            .appear(2)
        }
        .confirmationDialog("Удалить все попытки и фото?", isPresented: $confirmingClear) {
            Button("Удалить", role: .destructive) { model.clearAttempts() }
        }
    }

    @ViewBuilder private var telegram: some View {
        switch alerts.pairing {
        case .connected(let bot) where !editing:
            HStack {
                Tag(text: "Подключено · @\(bot)", color: Theme.green)
                Spacer()
                Button("Проверить связь") { alerts.sendTest() }.buttonStyle(PillButtonStyle())
                Button("Сменить") { editing = true }.buttonStyle(PillButtonStyle())
                Button("Отключить") { model.disconnectTelegram() }.buttonStyle(PillButtonStyle(kind: .destructive))
            }
            Divider()
            SettingRow(title: "Отправлять фото", detail: "Первое сообщение сразу, следующие — не чаще раза в минуту.") {
                Switch(isOn: Binding(get: { alerts.isEnabled }, set: { model.setAlertsEnabled($0) }))
            }
            if let error = alerts.lastError {
                Text("Последняя ошибка: \(error)").font(.system(size: 11.5)).foregroundStyle(Theme.amber)
            }
        case .waiting(let bot, let code):
            Text("Отправь боту этот код с телефона:").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
            Text(code).font(.system(size: 30, weight: .bold, design: .monospaced)).foregroundStyle(Theme.ink)
                .textSelection(.enabled)
            HStack {
                ProgressView().controlSize(.small)
                Text("Жду сообщение для @\(bot)…").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
                Button("Открыть бота") {
                    if let url = URL(string: "https://t.me/\(bot)?start=\(code)") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
                Button("Отмена") { editing = false; alerts.cancelPairing() }.buttonStyle(PillButtonStyle())
            }
        case .checking:
            HStack {
                ProgressView().controlSize(.small)
                Text("Проверяю токен…").font(.system(size: 12.5))
            }
        default:
            setup
        }
    }

    @ViewBuilder private var setup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("1. В Telegram открой @BotFather и отправь /newbot").font(.system(size: 12.5))
            Text("2. Придумай имя и скопируй токен вида 123456:AA…").font(.system(size: 12.5))
            Text("3. Вставь токен сюда и нажми «Подключить»").font(.system(size: 12.5))
        }
        .foregroundStyle(Theme.ink)
        HStack(spacing: 10) {
            SecureField("Токен бота", text: $token)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12).frame(height: 34)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
            Button("Подключить") {
                model.reconnectTelegram(token: token)
                token = ""
                editing = false
            }
            .buttonStyle(PillButtonStyle(kind: .primary))
            .disabled(token.isEmpty)
            if editing { Button("Отмена") { editing = false }.buttonStyle(PillButtonStyle()) }
        }
        if case .failed(let message) = alerts.pairing {
            Text(message).font(.system(size: 12)).foregroundStyle(Theme.red)
        }
        Text("Токен хранится зашифрованным на этом Mac и никуда, кроме Telegram, не отправляется.")
            .font(.system(size: 11.5)).foregroundStyle(Theme.muted)
    }
}

private struct AttemptRow: View {
    let record: IntruderRecord
    let alerts: AlertCenter
    let delivery: Bool
    @State private var image: NSImage?
    @State private var enlarged = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let image { Image(nsImage: image).resizable().scaledToFill() } else { Theme.border }
            }
            .frame(width: 64, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onTapGesture { enlarged = true }
            .popover(isPresented: $enlarged) {
                if let image { Image(nsImage: image).resizable().scaledToFit().frame(width: 520).padding(8) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(record.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                Text("\(record.place) · \(record.date.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "ru_RU"))))")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
            Spacer()
            if delivery {
                Tag(text: record.sent ? "Отправлено" : "В очереди", color: record.sent ? Theme.green : Theme.amber)
            }
        }
        .padding(.vertical, 8)
        .task { image = alerts.photo(record) }
    }
}
