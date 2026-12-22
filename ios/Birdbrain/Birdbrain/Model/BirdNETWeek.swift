import Foundation

/// BirdNET's "week": the Swift port of `weekOfYear48` in the web app's `src/model/geo.ts` (DECISIONS.md #4, #147).
///
/// Not an ISO week: the year is 48 slots, four per month, `(month - 1) * 4 + min(4, ceil(day / 7.75))`, so days
/// 1–7, 8–15, 16–23 and 24–31. `none` (-1) means no seasonal filter. `BirdNETWeekTests` checks every day of 2024
/// and 2026 against the TypeScript.
nonisolated enum BirdNETWeek {
    static let none = -1

    /// The week of `date` on the phone's local clock, as the web app's `Date.getMonth()` / `getDate()` give it.
    /// Always the Gregorian calendar: a phone set to, say, the Buddhist or Hebrew calendar must not change it.
    static func of(_ date: Date, timeZone: TimeZone = .current) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.month, .day], from: date)
        return of(month: parts.month!, day: parts.day!)
    }

    /// `month` 1–12, `day` 1–31.
    static func of(month: Int, day: Int) -> Int {
        let slot = min(4, max(1, Int((Double(day) / 7.75).rounded(.up))))
        return (month - 1) * 4 + slot
    }
}
