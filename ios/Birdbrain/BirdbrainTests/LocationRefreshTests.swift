import CoreLocation
import Foundation
import Testing
@testable import Birdbrain

/// The location filter during a long listen (#199).
struct LocationRefreshTests {
    private let ithaca = CLLocation(latitude: 42.4440, longitude: -76.5019)

    @Test func noFilterYetMeansWorkItOut() {
        #expect(LocationRefresh.needsRefilter(from: nil, weekThen: nil, to: ithaca, weekNow: 48))
    }

    @Test func aWalkAroundTheBlockKeepsIt() {
        let near = CLLocation(latitude: 42.4480, longitude: -76.5019) // about 450 m north
        #expect(near.distance(from: ithaca) < 1_000)
        #expect(!LocationRefresh.needsRefilter(from: ithaca, weekThen: 48, to: near, weekNow: 48))
    }

    @Test func aKilometreOrMoreWorksItOutAgain() {
        let farther = CLLocation(latitude: 42.4540, longitude: -76.5019) // about 1.1 km north
        #expect(farther.distance(from: ithaca) >= 1_000)
        #expect(LocationRefresh.needsRefilter(from: ithaca, weekThen: 48, to: farther, weekNow: 48))
    }

    @Test func aNewBirdNETWeekWorksItOutAgain() throws {
        // Past midnight on Dec 23 into Dec 24: BirdNET’s week 47 becomes 48 (four weeks a month, from the 1st, 8th,
        // 16th and 24th).
        var calendar = Calendar(identifier: .gregorian)
        let utc = try #require(TimeZone(identifier: "UTC"))
        calendar.timeZone = utc
        let before = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 23, minute: 58)))
        let after = before.addingTimeInterval(5 * 60)
        let weekBefore = BirdNETWeek.of(before, timeZone: utc), weekAfter = BirdNETWeek.of(after, timeZone: utc)
        #expect(weekBefore == 47 && weekAfter == 48)
        #expect(LocationRefresh.needsRefilter(from: ithaca, weekThen: weekBefore, to: ithaca, weekNow: weekAfter))
        // The same night inside one week changes nothing.
        let mid = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 23, minute: 58)))
        #expect(BirdNETWeek.of(mid, timeZone: utc) == BirdNETWeek.of(mid.addingTimeInterval(5 * 60), timeZone: utc))
    }

    @Test func checkedEveryFiveMinutes() {
        #expect(LocationRefresh.interval == 300 && LocationRefresh.maxAge < LocationRefresh.interval)
    }

    /// Locked right after Start (#225): the newest place of the last day filters until a fix arrives.
    @Test func theLastKnownPlaceStandsIn() {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        func place(_ latitude: Double, hoursAgo: Double, accuracy: Double = 1000) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: -93.7), altitude: 0, horizontalAccuracy: accuracy,
                       verticalAccuracy: -1, timestamp: now.addingTimeInterval(-hoursAgo * 3600))
        }
        #expect(LocationRefresh.lastKnown([place(41, hoursAgo: 5), place(42, hoursAgo: 1)], now: now)?.coordinate.latitude == 42)
        #expect(LocationRefresh.lastKnown([nil, place(41, hoursAgo: 23)], now: now)?.coordinate.latitude == 41)
        #expect(LocationRefresh.lastKnown([place(41, hoursAgo: 25), nil], now: now) == nil) // it may be another region
        #expect(LocationRefresh.lastKnown([place(41, hoursAgo: 1, accuracy: -1)], now: now) == nil) // not a valid fix
        #expect(LocationRefresh.lastKnown([], now: now) == nil)
    }
}
