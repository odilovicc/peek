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

@Suite struct ActivityPagingTests {
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!

    private func item(_ id: Int, _ kind: ActivityItem.Kind, hoursAgo: Double) -> ActivityItem {
        ActivityItem(id: id, date: now.addingTimeInterval(-hoursAgo * 3600), kind: kind, title: "", detail: "")
    }

    private var items: [ActivityItem] {
        [item(1, .unlock, hoursAgo: 1), item(2, .rejected, hoursAgo: 2), item(3, .spoof, hoursAgo: 30),
         item(4, .session, hoursAgo: 3), item(5, .appUnlock, hoursAgo: 24 * 10)]
    }

    @Test func filtersByPeriodAndCategory() {
        func ids(_ p: ActivityPeriod, _ c: ActivityCategory) -> [Int] {
            Activity.filter(items, period: p, category: c, now: now).map(\.id)
        }
        #expect(ids(.today, .everything) == [1, 2, 4])
        #expect(ids(.week, .refusals) == [2, 3])
        #expect(ids(.all, .entries) == [1, 5])
    }

    @Test func pagesAreClamped() {
        let many = (0..<19).map { item($0, .unlock, hoursAgo: 0) }
        #expect(Activity.pageCount(19, size: 8) == 3)
        #expect(Activity.pageCount(0, size: 8) == 1)
        #expect(Activity.page(many, 2, size: 8).map(\.id) == [16, 17, 18])
        #expect(Activity.page(many, 99, size: 8).map(\.id) == [16, 17, 18])
        #expect(Activity.page([], 0, size: 8).isEmpty)
    }

    @Test func badgeCountsOnlyUnseenRefusalsOfToday() {
        #expect(Activity.unseenRefusals(items, seenAt: .distantPast, now: now) == 1)
        #expect(Activity.unseenRefusals(items, seenAt: now, now: now) == 0)
    }
}
