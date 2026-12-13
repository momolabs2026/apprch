import Foundation

/// Fill-goal copy and week-strip counts.
/// Run: swiftc -parse-as-library -o /tmp/task-views-contract ios/Apprch/Models/TaskViews.swift ios/ApprchTests/TaskViewsContract.swift && /tmp/task-views-contract
@main
enum TaskViewsContract {
    static func main() {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        // Fill goal copy
        check(FillGoal.copy(done: 0, target: 8) == "0 of 8 today", "Nothing yet: \(FillGoal.copy(done: 0, target: 8))")
        check(FillGoal.copy(done: 3, target: 8) == "You’ve done 3", "Early on it should count what's done")
        check(FillGoal.copy(done: 4, target: 8) == "4 to go", "At halfway it should count what's left")
        check(FillGoal.copy(done: 6, target: 8) == "2 to go", "Past halfway it should count what's left")
        check(FillGoal.copy(done: 8, target: 8) == "Goal reached!", "At the goal")
        check(FillGoal.copy(done: 10, target: 8) == "Goal reached · 10 today", "Past the goal")
        check(FillGoal.copy(done: 1, target: 0) == "Goal reached!", "A zero target is treated as 1")
        check(FillGoal.fraction(done: 12, target: 8) == 1, "The fill tops out at full")

        // Week strip
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Monday 14 Dec 2026, mid-morning.
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 10))!
        func ago(_ n: Int) -> Date { calendar.date(byAdding: .day, value: -n, to: monday)! }

        let five: Set<Date> = [ago(0), ago(1), ago(2), ago(4), ago(6)]
        check(WeekStrip.count(doneDays: five, now: monday, calendar: calendar) == 5, "Five of the last seven days")
        check(WeekStrip.summary(count: 5) == "5 of 7 this week", "Summary copy")
        check(WeekStrip.days(doneDays: five, now: monday, calendar: calendar) == [true, false, true, false, true, true, true], "Days run oldest to today")
        let lastWeek: Set<Date> = [ago(1), ago(2), ago(3)]
        check(WeekStrip.count(doneDays: lastWeek, now: monday, calendar: calendar) == 3, "Monday doesn't reset the count")
        check(WeekStrip.count(doneDays: [ago(7), ago(8)], now: monday, calendar: calendar) == 0, "Older than 7 days doesn't count")
        check(WeekStrip.count(doneDays: [ago(0), ago(0).addingTimeInterval(3600)], now: monday, calendar: calendar) == 1, "Two logs on one day count once")

        // View kinds
        check(TaskViewKind.resolve(nil) == .heatmap, "Older tasks keep the heatmap")
        check(TaskViewKind.resolve("countdown") == .freshness, "Plants' countdown is the freshness meter")
        check(TaskViewKind.resolve("fillGoal") == .fillGoal, "Stored kinds round-trip")

        // Freshness
        let now = monday
        check(Freshness.remaining(lastDone: now, intervalDays: 7, now: now) == 1, "Just done is full")
        check(Freshness.remaining(lastDone: ago(7), intervalDays: 7, now: now) == 0, "Empty when due")
        check(Freshness.dueText(lastDone: ago(4), intervalDays: 7, toleranceDays: 2, now: now, calendar: calendar) == "Due in 3 days", "Due-in copy")
        check(Freshness.dueText(lastDone: ago(8), intervalDays: 7, toleranceDays: 2, now: now, calendar: calendar) == "1 day past due", "Inside tolerance")
        check(Freshness.dueText(lastDone: ago(10), intervalDays: 7, toleranceDays: 2, now: now, calendar: calendar) == "3 days overdue", "Past tolerance")

        if failures.isEmpty {
            print("Task views contract passed")
        } else {
            for failure in failures { print("FAIL: \(failure)") }
            exit(1)
        }
    }
}
