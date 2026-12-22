import Foundation
import Testing
@testable import Birdbrain

/// The web app's BirdNET weeks (weekOfYear48 in src/model/geo.ts), exported by scripts/export-ios-fixtures.mts.
struct BirdNETWeekTests {
    @Test func everyDayOf2024And2026MatchesTheWebApp() throws {
        let rows = try Fixture.rows("birdnet-weeks")
        #expect(rows.count == 366 + 365)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        for row in rows {
            let ymd = row[0].split(separator: "-").map { Int($0)! }
            // Midday, so no time-zone change can move the date.
            let date = calendar.date(from: DateComponents(year: ymd[0], month: ymd[1], day: ymd[2], hour: 12))!
            #expect(BirdNETWeek.of(date) == Int(row[1])!, "\(row[0])")
        }
    }

    @Test func slotBoundaries() {
        #expect(BirdNETWeek.of(month: 1, day: 1) == 1)
        #expect(BirdNETWeek.of(month: 1, day: 7) == 1)
        #expect(BirdNETWeek.of(month: 1, day: 8) == 2)
        #expect(BirdNETWeek.of(month: 1, day: 15) == 2)
        #expect(BirdNETWeek.of(month: 1, day: 16) == 3)
        #expect(BirdNETWeek.of(month: 1, day: 24) == 4)
        #expect(BirdNETWeek.of(month: 12, day: 31) == 48)
        #expect(BirdNETWeek.none == -1)
    }

    @Test func theLocalDateCountsNotUTC() {
        // 23:30 on Mar 31 in Chicago is already Apr 1 in UTC; the web app uses the phone's local date.
        let chicago = TimeZone(identifier: "America/Chicago")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = chicago
        let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 23, minute: 30))!
        #expect(BirdNETWeek.of(date, timeZone: chicago) == 12)
        #expect(BirdNETWeek.of(date, timeZone: TimeZone(identifier: "UTC")!) == 13)
    }
}
