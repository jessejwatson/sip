import Foundation
import Testing
@testable import Sip

/// Monday 30 November 2026, start of day. `daysAgo(n)` counts back from here.
private let baseDay = testCalendar.date(from: DateComponents(year: 2026, month: 11, day: 30))!

private func daysAgo(_ n: Int, hour: Int = 12, minute: Int = 0) -> Date {
    let day = testCalendar.date(byAdding: .day, value: -n, to: baseDay)!
    return testCalendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
}

/// A store whose clock ends at `now` (default: Monday 30 Nov, 10:00), goal 1000 ml.
/// Every day is a work day unless `weekdaysOnly`.
@MainActor
private func makeScoreStore(
    now: Date = daysAgo(0, hour: 10), weekdaysOnly: Bool = false
) -> (Store, TestClock) {
    let clock = TestClock(now)
    let (store, _) = makeStore(clock: clock)
    store.settings.goalML = 1000
    if !weekdaysOnly { store.settings.workDays = Set(Weekday.allCases) }
    return (store, clock)
}

/// Logs `ml` at noon on each day `daysAgo`, then puts the clock back.
@MainActor
private func seed(_ store: Store, _ clock: TestClock, _ ml: Int, on offsets: some Sequence<Int>) {
    let saved = clock.now
    for n in offsets {
        clock.now = daysAgo(n)
        store.log(ml)
    }
    clock.now = saved
    store.refreshDay()
}

@MainActor
@Suite("Hydration score")
struct HydrationScoreTests {
    @Test func metEveryDayGives100AndOverGoalDoesNotRaiseIt() {
        let (store, clock) = makeScoreStore()
        seed(store, clock, 1000, on: 1...20)
        #expect(store.hydrationScore(at: clock.now)?.score == 100)

        let (over, overClock) = makeScoreStore()
        seed(over, overClock, 3000, on: 1...20)
        #expect(over.hydrationScore(at: overClock.now)?.score == 100)

        // Overshooting on some days can't make up for missed ones.
        let (exact, exactClock) = makeScoreStore()
        seed(exact, exactClock, 1000, on: 1...10)
        seed(exact, exactClock, 250, on: 11...20)
        let (mixed, mixedClock) = makeScoreStore()
        seed(mixed, mixedClock, 2000, on: 1...10)
        seed(mixed, mixedClock, 250, on: 11...20)
        #expect(exact.hydrationScore(at: exactClock.now)?.score == mixed.hydrationScore(at: mixedClock.now)?.score)
    }

    @Test func partialCredit() {
        let (store, clock) = makeScoreStore()
        seed(store, clock, 500, on: 1...20)
        #expect(store.hydrationScore(at: clock.now)?.score == 50)
        #expect(HydrationScore.credit(totalML: 750, goalML: 1000) == 0.75)
        #expect(HydrationScore.credit(totalML: 2000, goalML: 1000) == 1)
        #expect(HydrationScore.credit(totalML: 500, goalML: 0) == 0)
    }

    @Test func leaveAndNonWorkDaysAreSkipped() {
        // Weekdays only. Days 1–2 ago are Sat/Sun, nothing logged; 3 and 4 ago are on leave.
        let (store, clock) = makeScoreStore(weekdaysOnly: true)
        store.setExcluded(true, on: daysAgo(3))
        store.setExcluded(true, on: daysAgo(4))
        let weekdays = (5...40).filter { store.isWorkDay(daysAgo($0)) }
        seed(store, clock, 1000, on: weekdays)
        let score = store.hydrationScore(at: clock.now)
        #expect(score?.score == 100)
        #expect(score?.days == 20)
    }

    @Test func unloggedDaysFollowTheSetting() {
        // Met every other day; nothing logged in between.
        let (store, clock) = makeScoreStore()
        seed(store, clock, 1000, on: stride(from: 1, through: 40, by: 2))
        #expect(store.settings.countsUnloggedDays)
        let counted = store.hydrationScore(at: clock.now)
        #expect(counted?.days == 20)
        #expect(counted!.score < 60 && counted!.score > 40)

        // Off: unlogged days are skipped and don't use up window slots.
        store.settings.countsUnloggedDays = false
        let skipped = store.hydrationScore(at: clock.now)
        #expect(skipped?.score == 100)
        #expect(skipped?.days == 20)
    }

    @Test func todayCountsOnceGoalMetOrDayEnded() {
        let (store, clock) = makeScoreStore() // 10:00 today, work day ends 16:30
        store.settings.countsUnloggedDays = false // so only seeded days count
        seed(store, clock, 1000, on: 1...10)
        #expect(store.hydrationScore(at: clock.now)?.days == 10)

        // Partly drunk mid-morning: skipped.
        store.log(500)
        #expect(store.hydrationScore(at: clock.now)?.days == 10)
        #expect(store.hydrationScore(at: clock.now)?.score == 100)

        // Goal met: counts.
        store.log(500)
        #expect(store.hydrationScore(at: clock.now)?.days == 11)

        // Day ended short of the goal: counts as partial.
        store.undoLast()
        clock.now = daysAgo(0, hour: 16, minute: 30)
        let ended = store.hydrationScore(at: clock.now)
        #expect(ended?.days == 11)
        #expect(ended!.score < 100)

        // Nothing logged by the end of the day: skipped with the setting off, 0 with it on.
        store.undoLast()
        #expect(store.hydrationScore(at: clock.now)?.days == 10)
        store.settings.countsUnloggedDays = true
        seed(store, clock, 1000, on: 11...30)
        #expect(store.hydrationScore(at: clock.now)?.score ?? 100 < 100)
        clock.now = daysAgo(0, hour: 16, minute: 29)
        #expect(store.hydrationScore(at: clock.now)?.score == 100)
    }

    @Test func twentyDayWindow() {
        let (store, clock) = makeScoreStore()
        seed(store, clock, 1000, on: 1...20)
        seed(store, clock, 100, on: 21...40) // older than the window: ignored
        let score = store.hydrationScore(at: clock.now)
        #expect(score?.score == 100)
        #expect(score?.days == 20)
    }

    @Test func ninetyDayLookback() {
        // Unlogged days skipped, so only logged days count. Today is day 0, so 89 days ago is the last one in.
        let (store, clock) = makeScoreStore()
        store.settings.countsUnloggedDays = false
        seed(store, clock, 1000, on: 85...89)
        seed(store, clock, 1000, on: 90...95)
        #expect(store.hydrationScore(at: clock.now)?.days == 5)

        let (short, shortClock) = makeScoreStore()
        short.settings.countsUnloggedDays = false
        seed(short, shortClock, 1000, on: 86...95)
        #expect(short.hydrationScore(at: shortClock.now) == nil)
    }

    @Test func recentDaysOutweighOlderOnes() {
        let (recentGood, c1) = makeScoreStore()
        seed(recentGood, c1, 1000, on: 1...10)
        seed(recentGood, c1, 100, on: 11...20)
        let (olderGood, c2) = makeScoreStore()
        seed(olderGood, c2, 100, on: 1...10)
        seed(olderGood, c2, 1000, on: 11...20)
        let a = recentGood.hydrationScore(at: c1.now)!.score
        let b = olderGood.hydrationScore(at: c2.now)!.score
        #expect(a > b)

        // Halves weigh 2:1 with a 10-day half-life.
        #expect(HydrationScore(credits: Array(repeating: 1, count: 10) + Array(repeating: 0, count: 10))?.score == 67)
        #expect(HydrationScore(credits: Array(repeating: 0, count: 10) + Array(repeating: 1, count: 10))?.score == 33)
    }

    @Test func fewerThanFiveDaysIsBuilding() {
        let (store, clock) = makeScoreStore()
        store.settings.countsUnloggedDays = false
        seed(store, clock, 1000, on: 1...4)
        #expect(store.hydrationScore(at: clock.now) == nil)
        seed(store, clock, 1000, on: [5])
        #expect(store.hydrationScore(at: clock.now)?.days == 5)
        #expect(HydrationScore(credits: [1, 1, 1, 1]) == nil)
    }

    @Test func bandBoundaries() {
        let cases: [(Int, HydrationScore.Band)] = [
            (100, .consistent), (90, .consistent), (89, .mostlyThere), (75, .mostlyThere),
            (74, .patchy), (50, .patchy), (49, .fallingShort), (0, .fallingShort),
        ]
        for (score, band) in cases {
            #expect(HydrationScore.Band(score: score) == band, "score \(score)")
        }
        #expect(HydrationScore.Band.consistent.title == "Consistent")
        #expect(HydrationScore.Band.mostlyThere.title == "Mostly there")
        #expect(HydrationScore.Band.patchy.title == "Patchy")
        #expect(HydrationScore.Band.fallingShort.title == "Falling short")
        #expect(HydrationScore(credits: Array(repeating: 0.5, count: 20))?.band == .patchy)
    }

    @Test func trend() {
        func credits(_ recent: Double, _ older: Double, olderCount: Int = 10) -> [Double] {
            Array(repeating: recent, count: 10) + Array(repeating: older, count: olderCount)
        }
        #expect(HydrationScore.trend(credits(1.0, 0.9)) == .up)
        #expect(HydrationScore.trend(credits(0.95, 0.9)) == .up) // exactly 5 points
        #expect(HydrationScore.trend(credits(0.8, 0.9)) == .down)
        #expect(HydrationScore.trend(credits(0.85, 0.9)) == .down) // exactly 5 points
        #expect(HydrationScore.trend(credits(0.93, 0.9)) == .flat)
        #expect(HydrationScore.trend(credits(1.0, 0.0, olderCount: 4)) == nil)
        #expect(HydrationScore.trend(credits(1.0, 0.0, olderCount: 5)) == .up)
        #expect(HydrationScore(credits: Array(repeating: 1, count: 12))?.trend == nil)

        let (store, clock) = makeScoreStore()
        seed(store, clock, 1000, on: 1...10)
        seed(store, clock, 500, on: 11...20)
        #expect(store.hydrationScore(at: clock.now)?.trend == .up)
    }

    @Test func daysBeforeTheFirstDrinkDontCount() {
        // A new user with four days logged is still building, not scored against months of empty days.
        let (store, clock) = makeScoreStore()
        #expect(store.hydrationScore(at: clock.now) == nil)
        seed(store, clock, 1000, on: 1...4)
        #expect(store.hydrationScore(at: clock.now) == nil)
        seed(store, clock, 1000, on: [5])
        let score = store.hydrationScore(at: clock.now)
        #expect(score?.days == 5)
        #expect(score?.score == 100)
    }

    @Test func pastDaysUseTheirSavedGoal() {
        let (store, clock) = makeScoreStore()
        seed(store, clock, 1000, on: 1...20) // goal was 1000 then
        store.settings.goalML = 2000
        #expect(store.hydrationScore(at: clock.now)?.score == 100)
    }
}

@Suite("Hydration score row")
struct HydrationScoreRowTests {
    private func score(_ credits: [Double]) -> HydrationScore { HydrationScore(credits: credits)! }

    @Test func arrowOnlyForUpOrDown() {
        #expect(HydrationScoreRow.trendSymbol(.up) == "arrow.up.right")
        #expect(HydrationScoreRow.trendSymbol(.down) == "arrow.down.right")
        #expect(HydrationScoreRow.trendSymbol(.flat) == nil)
        #expect(HydrationScoreRow.trendSymbol(nil) == nil)
    }

    @Test func accessibilityLabel() {
        let up = score(Array(repeating: 1, count: 10) + Array(repeating: 0.5, count: 10))
        #expect(HydrationScoreRow.accessibilityLabel(up) == "Hydration score \(up.score) out of 100, \(up.band.title), trending up")
        let flat = score(Array(repeating: 1, count: 20))
        #expect(HydrationScoreRow.accessibilityLabel(flat) == "Hydration score 100 out of 100, Consistent")
        #expect(HydrationScoreRow.accessibilityLabel(nil) == "Hydration score: building your score")
        #expect(HydrationScoreRow.help(nil).contains("after 5 work days"))
    }
}

@Suite("Hydration score setting")
struct HydrationScoreSettingTests {
    @Test func oldSettingsDecodeWithDefault() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(UserSettings())) as! [String: Any]
        json.removeValue(forKey: "countUnloggedDays")
        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(UserSettings.self, from: data)
        #expect(decoded.countUnloggedDays == nil)
        #expect(decoded.countsUnloggedDays)
    }

    @Test func roundTrips() throws {
        var settings = UserSettings()
        settings.countsUnloggedDays = false
        let decoded = try JSONDecoder().decode(UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(!decoded.countsUnloggedDays)
    }
}
