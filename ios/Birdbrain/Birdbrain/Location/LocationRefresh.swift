import CoreLocation

/// Keeping the location filter right during a long listen (#199): the web app takes one fix per Start, but the iPhone
/// can listen for hours with the screen off. Every `interval` while listening the phone's position is read again (it
/// also stamps new sightings), and the filter is worked out again when the phone has moved `distance` or more from
/// where it was worked out, or a new BirdNET week has begun.
nonisolated enum LocationRefresh {
    static let interval: TimeInterval = 5 * 60
    /// About the location filter's grain (a fix is asked for to about a kilometre).
    static let distance: CLLocationDistance = 1_000
    /// A fix older than this is not "fresh" for a check.
    static let maxAge: TimeInterval = 60

    /// Older than this the phone may be anywhere: better every species than another region's.
    static let lastKnownAge: TimeInterval = 24 * 3600

    /// The newest usable place among `places`, if it is recent enough to filter for (#225).
    static func lastKnown(_ places: [CLLocation?], now: Date) -> CLLocation? {
        places.compactMap(\.self)
            .filter { $0.horizontalAccuracy >= 0 && now.timeIntervalSince($0.timestamp) <= lastKnownAge }
            .max { $0.timestamp < $1.timestamp }
    }

    /// Whether the filter worked out at `then` in week `weekThen` is out of date at `now` in week `weekNow`.
    static func needsRefilter(from then: CLLocation?, weekThen: Int?, to now: CLLocation, weekNow: Int) -> Bool {
        guard let then, let weekThen else { return true }
        return weekNow != weekThen || now.distance(from: then) >= distance
    }
}
