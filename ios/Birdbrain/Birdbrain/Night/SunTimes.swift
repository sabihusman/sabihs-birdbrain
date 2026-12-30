import Foundation

/// Sunrise and sunset for a place and a day, worked out on the phone (the sunrise equation; good to a couple of minutes
/// at everyday latitudes). For the night page (DECISIONS.md #219).
nonisolated enum SunTimes {
    /// The sun's rise and set on the local day holding `day`; nil where it does not do both that day (polar summer, winter).
    static func riseAndSet(on day: Date, latitude: Double, longitude: Double, calendar: Calendar = .current) -> (rise: Date, set: Date)? {
        let noon = calendar.startOfDay(for: day).addingTimeInterval(12 * 3600)
        func julian(_ d: Date) -> Double { d.timeIntervalSince1970 / 86_400 + 2_440_587.5 }
        func date(_ j: Double) -> Date { Date(timeIntervalSince1970: (j - 2_440_587.5) * 86_400) }
        func sine(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
        let j2000 = 2_451_545.0
        let cycle = (julian(noon) - j2000 + longitude / 360).rounded() - longitude / 360 // days since 2000, at this place's noon
        let anomaly = (357.5291 + 0.98560028 * cycle).truncatingRemainder(dividingBy: 360)
        let centre = 1.9148 * sine(anomaly) + 0.02 * sine(2 * anomaly) + 0.0003 * sine(3 * anomaly)
        let ecliptic = (anomaly + centre + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = j2000 + cycle + 0.0053 * sine(anomaly) - 0.0069 * sine(2 * ecliptic)
        let sinDeclination = sine(ecliptic) * sine(23.4397)
        let cosHour = (sine(-0.833) - sine(latitude) * sinDeclination)
            / (cos(latitude * .pi / 180) * (1 - sinDeclination * sinDeclination).squareRoot())
        guard cosHour.isFinite, abs(cosHour) < 1 else { return nil }
        let half = acos(cosHour) / (2 * .pi)
        return (date(transit - half), date(transit + half))
    }
}

/// One night: from sunset to an hour after sunrise, so the morning's first singers belong to it. Without a place, or
/// where the sun does not set, from 8 in the evening to 7 in the morning.
nonisolated struct Night: Equatable, Hashable, Identifiable, Sendable {
    let start: Date, end: Date
    /// Nil without a place.
    let sunrise: Date?
    var id: Date { start }

    static let afterSunrise: TimeInterval = 3600

    /// The night that begins in the evening of `day`.
    init(eveningOf day: Date, latitude: Double?, longitude: Double?, calendar: Calendar = .current) {
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        if let latitude, let longitude,
           let tonight = SunTimes.riseAndSet(on: day, latitude: latitude, longitude: longitude, calendar: calendar),
           let morning = SunTimes.riseAndSet(on: next, latitude: latitude, longitude: longitude, calendar: calendar),
           tonight.set < morning.rise {
            start = tonight.set
            sunrise = morning.rise
            end = morning.rise.addingTimeInterval(Self.afterSunrise)
        } else {
            start = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: day) ?? day
            end = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: next) ?? next
            sunrise = nil
        }
    }

    /// The night `time` falls in; nil by day.
    static func containing(_ time: Date, latitude: Double?, longitude: Double?, calendar: Calendar = .current) -> Night? {
        for back in [0, -1] {
            guard let day = calendar.date(byAdding: .day, value: back, to: time) else { continue }
            let night = Night(eveningOf: day, latitude: latitude, longitude: longitude, calendar: calendar)
            if night.contains(time) { return night }
        }
        return nil
    }

    /// The night going on at `time`, or by day the one that comes next.
    static func coming(_ time: Date, latitude: Double?, longitude: Double?, calendar: Calendar = .current) -> Night {
        containing(time, latitude: latitude, longitude: longitude, calendar: calendar)
            ?? Night(eveningOf: time, latitude: latitude, longitude: longitude, calendar: calendar)
    }

    func contains(_ time: Date) -> Bool { time >= start && time < end }
}
