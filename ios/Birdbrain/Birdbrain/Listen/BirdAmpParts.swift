import Foundation

/// BirdAmp's pure parts (ports of `src/ui/birdamp/library.ts`, `lcd.ts` and `windows.ts`; DECISIONS.md #110, #111,
/// on the iPhone #172): the playlist's tabs and rows, the LCD readouts, and the three windows' order and state.
nonisolated enum BirdAmp {
    // MARK: Playlist

    enum Tab: String, CaseIterable, Identifiable, Sendable {
        case heard, today, all, near
        var id: String { rawValue }
        var label: String {
            switch self {
            case .heard: "Heard"
            case .today: "Today"
            case .all: "All birds"
            case .near: "Near you"
            }
        }
        var search: String {
            switch self {
            case .heard: "Search heard birds…"
            case .today: "Search today’s birds…"
            case .all: "Search all your birds…"
            case .near: "Search birds near you…"
            }
        }
    }

    struct Row: Equatable, Identifiable, Sendable {
        let scientific: String
        let common: String
        /// "best 95% · Heard once · 11:15 AM" and the like (the second line).
        let detail: String
        /// The number on the right ("95%"), or "✓" on NEAR YOU for a bird spotted on this phone.
        let right: String
        var id: String { scientific }
    }

    struct HeardBird: Sendable {
        let scientific: String
        let common: String
        let best: Double
        let windows: Int
        let lastHeard: Date
    }

    struct SavedSighting: Sendable {
        let scientific: String
        let common: String
        let lastTime: Date
        let peakConfidence: Double
    }

    static func pct(_ p: Double) -> String { "\(Int((p * 100).rounded()))%" }

    static func heardLabel(_ n: Int) -> String { n == 1 ? "Heard once" : "Heard \(n) times" }

    static func seenLabel(_ n: Int) -> String { n == 1 ? "Seen once" : n == 2 ? "Seen twice" : "Seen \(n) times" }

    static func clockShort(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// HEARD: this session's birds, newest first (the order they come in).
    static func heardRows(_ birds: [HeardBird]) -> [Row] {
        birds.map {
            Row(scientific: $0.scientific, common: $0.common,
                detail: "best \(pct($0.best)) · \(heardLabel($0.windows)) · \(clockShort($0.lastHeard))", right: pct($0.best))
        }
    }

    /// TODAY and ALL BIRDS: one row per species, newest first. `since` keeps only sightings from then on.
    static func sightingRows(_ sightings: [SavedSighting], since: Date? = nil, now: Date = .now,
                             calendar: Calendar = .current) -> [Row] {
        var by: [String: (common: String, best: Double, last: Date, n: Int)] = [:]
        for s in sightings {
            if let since, s.lastTime < since { continue }
            if var g = by[s.scientific] {
                g.n += 1
                g.best = max(g.best, s.peakConfidence)
                g.last = max(g.last, s.lastTime)
                by[s.scientific] = g
            } else {
                by[s.scientific] = (s.common, s.peakConfidence, s.lastTime, 1)
            }
        }
        let today = calendar.startOfDay(for: now)
        return by.sorted { $0.value.last != $1.value.last ? $0.value.last > $1.value.last : $0.key < $1.key }.map { sci, g in
            let when = g.last >= today ? clockShort(g.last) : g.last.formatted(.dateTime.day().month(.abbreviated))
            return Row(scientific: sci, common: g.common, detail: "best \(pct(g.best)) · \(seenLabel(g.n)) · \(when)",
                       right: pct(g.best))
        }
    }

    /// NEAR YOU: alphabetical, ✓ for the ones spotted on this phone.
    static func nearRows(_ species: [(common: String, scientific: String)], spotted: Set<String>) -> [Row] {
        species.sorted { $0.common.localizedStandardCompare($1.common) == .orderedAscending }.map {
            let seen = spotted.contains($0.scientific)
            return Row(scientific: $0.scientific, common: $0.common, detail: seen ? "✓ spotted" : "", right: seen ? "✓" : "")
        }
    }

    static func filter(_ rows: [Row], query: String) -> [Row] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return rows }
        return rows.filter { $0.common.lowercased().contains(q) || $0.scientific.lowercased().contains(q) }
    }

    private static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : many ?? one + "s")"
    }

    /// The playlist's total box, where Winamp shows the total time.
    static func totalText(_ tab: Tab, rows: Int, detections: Int = 0) -> String {
        switch tab {
        case .heard: "\(plural(rows, "bird")) · \(detections) det"
        case .today: "\(plural(rows, "bird")) today"
        case .all: plural(rows, "bird")
        case .near: plural(rows, "species", "species")
        }
    }

    /// What an empty list says instead.
    static func emptyText(_ tab: Tab, noLocation: String? = nil) -> String {
        switch tab {
        case .heard: "No birds yet this session. Repeats within 30 s count once."
        case .today: "No birds saved today yet."
        case .all: "No birds spotted yet."
        case .near: noLocation ?? "No local list yet."
        }
    }

    /// The web app's `confidenceWords`: judged on the percentage shown, so "Likely · 90%" can never appear.
    static func confidenceWords(_ p: Double) -> String {
        let pct = Int((p * 100).rounded())
        return pct >= 90 ? "Very likely" : pct >= 70 ? "Likely" : "Possible"
    }

    /// The marquee's bird, with Winamp's *** separators.
    static func marquee(common: String, scientific: String, best: Double) -> String {
        "*** \(common) — \(scientific) — \(pct(best)) — \(confidenceWords(best)) ***"
    }

    // MARK: LCD

    /// The big clock: "00:47", "12:05", "1:02:03".
    static func lcdClock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = s % 3600 / 60, r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%02d:%02d", m, r)
    }

    // MARK: Windows

    enum WindowID: String, Codable, CaseIterable, Identifiable, Sendable {
        case player, confidence, library
        var id: String { rawValue }
        var title: String {
            switch self {
            case .player: "BirdbrainAmp"
            case .confidence: "Confidence"
            case .library: "BirdAmp Playlist"
            }
        }
    }

    enum WindowState: String, Codable, Sendable {
        /// Full size.
        case open
        /// Windowshade: one thin bar.
        case min
        /// Gone; the "Windows hidden" bar brings it back.
        case closed
    }

    /// The windows' order down the screen and each one's state, saved per phone.
    struct Windows: Codable, Equatable, Sendable {
        var order: [WindowID]
        var state: [String: WindowState]

        static let key = "birdbrain.birdamp.v1"
        static let standard = Windows(order: WindowID.allCases, state: Dictionary(uniqueKeysWithValues: WindowID.allCases.map { ($0.rawValue, .open) }))

        subscript(_ id: WindowID) -> WindowState { state[id.rawValue] ?? .open }

        /// Anything unreadable falls back to the default; a saved order must name each window once.
        static func parse(_ data: Data?) -> Windows {
            var out = standard
            guard let data, let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return out }
            if let order = raw.order?.compactMap(WindowID.init(rawValue:)), order.count == WindowID.allCases.count,
               Set(order).count == order.count {
                out.order = order
            }
            for id in WindowID.allCases {
                if let s = raw.state?[id.rawValue].flatMap(WindowState.init(rawValue:)) { out.state[id.rawValue] = s }
            }
            return out
        }

        private struct Raw: Decodable {
            let order: [String]?
            let state: [String: String]?
        }

        /// One place up (-1) or down (+1).
        func moved(_ id: WindowID, by step: Int) -> Windows {
            guard let i = order.firstIndex(of: id) else { return self }
            var next = self
            next.order.remove(at: i)
            next.order.insert(id, at: min(max(0, i + step), next.order.count))
            return next
        }

        func setting(_ id: WindowID, _ s: WindowState) -> Windows {
            var next = self
            next.state[id.rawValue] = s
            return next
        }

        /// EQ and PL, as in Winamp: show the window if it is not fully open, hide it if it is.
        func toggled(_ id: WindowID) -> Windows { setting(id, self[id] == .open ? .closed : .open) }

        var hidden: [WindowID] { order.filter { self[$0] == .closed } }

        static func load(_ defaults: UserDefaults = .standard) -> Windows { parse(defaults.data(forKey: key)) }

        func save(_ defaults: UserDefaults = .standard) {
            if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
        }
    }
}
