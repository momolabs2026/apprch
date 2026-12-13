import Foundation

/// Due-state math and the forgiving streak rule.
/// Run: swiftc -parse-as-library -o /tmp/schedule-contract ios/Apprch/Models/TaskSchedule.swift ios/Apprch/Models/Streaks.swift ios/ApprchTests/ScheduleContract.swift && /tmp/schedule-contract
@main
enum ScheduleContract {
    static func main() {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 18))!
        func daysAgo(_ n: Int, hour: Int = 9) -> Date {
            let day = calendar.date(byAdding: .day, value: -n, to: calendar.startOfDay(for: now))!
            return calendar.date(byAdding: .hour, value: hour, to: day)!
        }
        func due(_ last: Date?, _ interval: Int, _ tolerance: Int) -> DueState? {
            TaskSchedule.dueState(lastDone: last, intervalDays: interval, toleranceDays: tolerance, now: now, calendar: calendar)
        }

        // Due states
        check(due(nil, 1, 0) == nil, "A task never done has no due state")
        check(due(daysAgo(0), 1, 0) == .fresh, "Daily task done today should be Fresh")
        check(due(daysAgo(1), 1, 0) == .dueSoon, "Daily task done yesterday should be Due soon")
        check(due(daysAgo(2), 1, 0) == .overdue, "Daily task done 2 days ago should be Overdue")
        check(due(daysAgo(1, hour: 23), 1, 0) == .dueSoon, "Late last night still counts as yesterday")
        check(due(daysAgo(6), 7, 2) == .fresh, "Weekly task at day 6 should be Fresh")
        check(due(daysAgo(7), 7, 2) == .dueSoon, "Weekly task at day 7 should be Due soon")
        check(due(daysAgo(9), 7, 2) == .dueSoon, "Weekly task at the last tolerance day should be Due soon")
        check(due(daysAgo(10), 7, 2) == .overdue, "Weekly task past tolerance should be Overdue")
        check(due(daysAgo(0), 0, -3) == .fresh, "Bad interval/tolerance values are clamped")

        // Streaks
        func streak(_ offsets: [Int], forgiving: Bool = true) -> Int {
            Streaks.count(doneDays: Set(offsets.map { daysAgo($0) }), today: now, forgiving: forgiving, calendar: calendar)
        }
        check(streak([]) == 0, "No logs, no streak")
        check(streak([0, 1, 2]) == 3, "Three days in a row ending today")
        check(streak([1, 2, 3]) == 3, "Today not done yet keeps yesterday's streak")
        check(streak([0, 2, 3]) == 3, "One missed day is forgiven")
        check(streak([0, 2, 3], forgiving: false) == 1, "Strict mode breaks on a miss")
        check(streak([0, 2, 4, 5]) == 2, "Only one miss forgiven within a week")
        check(streak([0, 2, 3, 4, 5, 6, 7, 8, 10, 11]) == 10, "A second miss a week later is forgiven too")
        check(streak([0, 3, 4]) == 1, "Two missed days in a row break the streak")
        check(streak([3, 4]) == 0, "Nothing since three days ago is no streak")
        check(streak([0, 0, 1]) == 2, "Several logs on one day count once")

        if failures.isEmpty {
            print("Schedule contract passed")
        } else {
            for failure in failures { print("FAIL: \(failure)") }
            exit(1)
        }
    }
}
