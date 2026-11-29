import Foundation
import Testing
@testable import Peek

@Suite struct ActivityTests {
    // Real lines from the 2026-11-29 journal.
    private let journal = """
    2026-11-29 00:12:28.268  [vault] session opened (Touch ID) until 8:12 AM
    2026-11-29 00:12:52.796  [match] MATCH Я · centroid 0.812 · best sample 0.818 · 4.6s
    2026-11-29 00:12:53.155  [type] ACCEPTED — SecurityAgent prompt gone 0.2s after typing
    2026-11-29 00:14:35.992  [match] MATCH Я · centroid 0.802 · best sample 0.796 · 2.2s
    2026-11-29 00:14:36.559  [type] ACCEPTED — lock screen gone 0.4s after typing
    2026-11-29 00:18:25.722  [scan] failed: Похоже на фото или экран · 2.7s
    2026-11-29 00:19:06.816  [scan] failed: Лицо не найдено · 8.1s
    garbage line
    """

    private var now: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
    }

    @Test func feedIsNewestFirstAndFriendly() {
        let items = Activity.items(from: journal)
        #expect(items.map(\.kind) == [.rejected, .spoof, .unlock, .prompt, .session])
        #expect(items[0].detail == "Лицо не найдено")
    }

    @Test func countsTodayAndAveragesMatchTime() {
        let s = Activity.stats(from: journal, now: now)
        #expect(s.unlocksToday == 1)
        #expect(s.promptsToday == 1)
        #expect(s.rejectedToday == 2)
        #expect(abs((s.averageSeconds ?? 0) - 3.4) < 0.001)
    }

    @Test func otherDaysAreNotCounted() {
        let s = Activity.stats(from: journal, now: now.addingTimeInterval(3 * 86400))
        #expect(s == ActivityStats())
    }
}

@Suite struct AppLockActivityTests {
    private let journal = """
    2026-11-29 16:00:00.000  [scan] start · context: app Telegram · liveness: heavy
    2026-11-29 16:00:03.000  [scan] failed: Не узнал · 3.0s
    2026-11-29 16:00:03.001  [applock] failed Telegram: Не узнал
    2026-11-29 16:00:03.002  [applock] lockout Telegram 60s
    2026-11-29 16:02:00.000  [applock] unlocked Telegram (Touch ID)
    """

    @Test func appEventsAppearOnce() {
        let items = Activity.items(from: journal)
        #expect(items.map(\.kind) == [.appUnlock, .spoof, .rejected])
        #expect(items[1].detail == "Telegram")
        #expect(items[0].detail == "Telegram (Touch ID)")
    }
}
