import Foundation

/// Streak rules, kept free of UI so they can be unit tested.
enum Streaks {
    /// AppStorage key for Profile › "Show streaks". On by default.
    static let showKey = "showStreaks"

    static var isShown: Bool {
        UserDefaults.standard.object(forKey: showKey) as? Bool ?? true
    }

    /// A missed day is forgiven once in any 7 days, so one off day doesn't wipe out a streak.
    static let graceWindowDays = 7

    /// Done days in a row ending today, or ending yesterday if today isn't done yet.
    /// With `forgiving`, one missed day per week is skipped over instead of ending the streak.
    /// Forgiven days don't add to the count.
    static func count(
        doneDays: Set<Date>,
        today: Date = Date(),
        forgiving: Bool = true,
        calendar: Calendar = .current
    ) -> Int {
        let days = Set(doneDays.map { calendar.startOfDay(for: $0) })
        guard !days.isEmpty else { return 0 }

        func previous(_ day: Date) -> Date {
            calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }

        var day = calendar.startOfDay(for: today)
        // Today still being open never breaks a streak.
        if !days.contains(day) { day = previous(day) }

        var count = 0
        var lastGrace: Date?
        let earliest = days.min() ?? day
        while day >= earliest {
            if days.contains(day) {
                count += 1
                day = previous(day)
                continue
            }
            // A miss: forgive it only if there was a streak to protect, the day before was done,
            // and no other miss was forgiven in the last week.
            let graceFree = lastGrace.map {
                (calendar.dateComponents([.day], from: day, to: $0).day ?? 0) >= graceWindowDays
            } ?? true
            let before = previous(day)
            if forgiving, count > 0, graceFree, days.contains(before) {
                lastGrace = day
                day = before
                continue
            }
            break
        }
        return count
    }
}
