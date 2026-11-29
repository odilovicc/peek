// Turns the event journal into the dashboard's activity feed and statistics. Pure, unit-tested.

import Foundation

struct ActivityItem: Identifiable, Equatable {
    enum Kind: Equatable { case unlock, appUnlock, prompt, rejected, spoof, session, setup }

    let id: Int
    let date: Date
    let kind: Kind
    let title: String
    let detail: String
}

struct ActivityStats: Equatable {
    var unlocksToday = 0
    var promptsToday = 0
    var rejectedToday = 0
    /// Mean seconds from scan start to match, over today's successful scans.
    var averageSeconds: Double?
}

enum Activity {
    private static let parser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    private struct Line {
        let date: Date
        let category: String
        let message: String
    }

    private static func split(_ raw: Substring) -> Line? {
        // "2026-11-29 00:12:52.796  [match] MATCH …"
        guard raw.count > 26, let date = parser.date(from: String(raw.prefix(23))),
              let open = raw.firstIndex(of: "["), let close = raw.firstIndex(of: "]"), open < close else { return nil }
        let category = String(raw[raw.index(after: open)..<close])
        let message = String(raw[raw.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        return Line(date: date, category: category, message: message)
    }

    /// Newest first.
    static func items(from journal: String) -> [ActivityItem] {
        let lines = journal.split(separator: "\n")
        // Failures of app-lock scans are reported by their own "applock" lines — don't list them twice.
        func isAppScan(_ index: Int) -> Bool {
            lines[..<index].last { $0.contains("[scan] start · context: ") }?.contains("context: app ") ?? false
        }
        return lines.enumerated().compactMap { index, raw -> ActivityItem? in
            guard let line = split(raw) else { return nil }
            let m = line.message
            func item(_ kind: ActivityItem.Kind, _ title: String, _ detail: String) -> ActivityItem {
                ActivityItem(id: index, date: line.date, kind: kind, title: title, detail: detail)
            }
            switch line.category {
            case "type" where m.hasPrefix("ACCEPTED"):
                return m.contains("lock screen")
                    ? item(.unlock, "Мак открыт лицом", "Экран блокировки")
                    : item(.prompt, "Пароль вписан за тебя", "Системное окно")
            case "type" where m.hasPrefix("NOT ACCEPTED"):
                return item(.rejected, "Пароль не принят", "Обнови пароль в Peek")
            case "scan" where m.hasPrefix("failed: ") && !isAppScan(index):
                let reason = m.dropFirst("failed: ".count).components(separatedBy: " · ").first ?? ""
                return reason.contains("фото")
                    ? item(.spoof, "Отклонена подделка", reason)
                    : item(.rejected, "Вход отклонён", reason)
            case "vault" where m.hasPrefix("session opened"):
                return item(.session, "Сессия Touch ID открыта", "")
            case "applock" where m.hasPrefix("unlocked "):
                return item(.appUnlock, "Приложение открыто", String(m.dropFirst("unlocked ".count)))
            case "applock" where m.hasPrefix("failed "):
                return item(.rejected, "Приложение не открыто", String(m.dropFirst("failed ".count)))
            case "applock" where m.hasPrefix("lockout "):
                return item(.spoof, "Блокировка на минуту", String(m.dropFirst("lockout ".count).dropLast(4)))
            case "setup" where m.hasPrefix("enrollment saved"):
                return item(.setup, "Лицо отсканировано", "")
            case "setup" where m == "password updated":
                return item(.setup, "Пароль обновлён", "")
            default:
                return nil
            }
        }
        .reversed()
    }

    static func stats(from journal: String, now: Date = Date(), calendar: Calendar = .current) -> ActivityStats {
        var stats = ActivityStats()
        for item in items(from: journal) where calendar.isDate(item.date, inSameDayAs: now) {
            switch item.kind {
            case .unlock: stats.unlocksToday += 1
            case .prompt: stats.promptsToday += 1
            case .rejected, .spoof: stats.rejectedToday += 1
            case .appUnlock, .session, .setup: break
            }
        }
        let durations = journal.split(separator: "\n").compactMap { raw -> Double? in
            guard let line = split(raw), calendar.isDate(line.date, inSameDayAs: now),
                  line.category == "match", line.message.hasPrefix("MATCH "),
                  let last = line.message.components(separatedBy: " · ").last, last.hasSuffix("s") else { return nil }
            return Double(last.dropLast())
        }
        if !durations.isEmpty { stats.averageSeconds = durations.reduce(0, +) / Double(durations.count) }
        return stats
    }
}
