import Foundation
import Observation

/// The Species list (DECISIONS.md #41, #44, #186), as the web app's Species tab: `searchSpecies`
/// (`src/model/labels.ts`), `scopeSpeciesList` (`src/species/list-scope.ts`), `filterLocal`, `localIndices` and
/// `maxOverWeeks` (`src/species/local.ts`). `SpeciesListTests` checks them against the web app's own output.
nonisolated enum SpeciesList {
    /// Lowercase, accents and apostrophes gone (`normalizeForSearch`).
    static func normalize(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
            .lowercased()
    }

    /// Species matching `query`, best first: common name starts with it, then a word of it does, then the
    /// scientific name starts with it, then either contains it; ties by common name.
    static func search(_ list: [Species], query: String, limit: Int = 50) -> [Species] {
        let q = normalize(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return Array(list.prefix(limit)) }
        var scored: [(Int, Species)] = []
        for s in list {
            let common = normalize(s.common), sci = normalize(s.scientific)
            let score: Int
            if common.hasPrefix(q) { score = 0 }
            else if common.split(whereSeparator: { $0 == " " || $0 == "-" || $0.isWhitespace }).contains(where: { $0.hasPrefix(q) }) { score = 1 }
            else if sci.hasPrefix(q) { score = 2 }
            else if common.contains(q) { score = 3 }
            else if sci.contains(q) { score = 4 }
            else { continue }
            scored.append((score, s))
        }
        let english = Locale(identifier: "en")
        // A stable sort, as JavaScript's: equal names keep the list's order.
        let ordered = scored.enumerated().sorted { a, b in
            if a.element.0 != b.element.0 { return a.element.0 < b.element.0 }
            let c = a.element.1.common.compare(b.element.1.common, locale: english)
            return c == .orderedSame ? a.offset < b.offset : c == .orderedAscending
        }
        return ordered.prefix(limit).map(\.element.1)
    }

    /// Each class's best week out of the location model's 48 (`maxOverWeeks`).
    static func maxOverWeeks(_ weeks: [[Float]]) -> [Float] {
        guard var out = weeks.first.map({ $0.map { _ in Float(0) } }) else { return [] }
        for row in weeks { for i in row.indices where row[i] > out[i] { out[i] = row[i] } }
        return out
    }

    /// Classes whose best week reaches the threshold (`localIndices`).
    static func localIndices(_ maxProbs: [Float], threshold: Float = Detections.locationThreshold) -> Set<Int> {
        Set(maxProbs.indices.filter { maxProbs[$0] >= threshold })
    }

    struct Input {
        /// Birds (and non-bird classes when shown), in label order.
        var all: [Species]
        var local: Set<Int>?
        /// Why there is no local list ("All species: no location …").
        var localNote: String?
        var showAll = false
        var spotted: Set<String> = []
        var spottedOnly = false
        var friendSpecies: Set<String> = []
        var friendsAvailable = false
        var friendsOnly = false
        var friendCount = 0
    }

    struct Scope {
        let shown: [Species]
        let line: String
        let note: String?
        /// "info" explains the list; "status" says why it is not what it would normally be.
        let noteIsInfo: Bool
        let spottedCount: String
        let friendsCount: String
        let friendsOnly: Bool
    }

    private static func count(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "en_US"))) }

    /// What the list shows and what its count line and note say (`scopeSpeciesList`). "Spotted by me" and "by
    /// friends" bypass the local scope (a bird heard on a trip is still one you spotted) and combine with OR.
    static func scope(_ i: Input) -> Scope {
        let friendsOnly = i.friendsAvailable && i.friendsOnly
        let total = i.all.count
        let localList = i.local.map { set in i.all.filter { set.contains($0.index) } }
        let localShown = localList.map { i.showAll ? i.all : $0 } ?? i.all
        let shown: [Species]
        switch (i.spottedOnly, friendsOnly) {
        case (true, true): shown = i.all.filter { i.spotted.contains($0.scientific) || i.friendSpecies.contains($0.scientific) }
        case (true, false): shown = i.all.filter { i.spotted.contains($0.scientific) }
        case (false, true): shown = i.all.filter { i.friendSpecies.contains($0.scientific) }
        case (false, false): shown = localShown
        }
        let subject: String? = switch (i.spottedOnly, friendsOnly) {
        case (true, true): "you or your friends"
        case (true, false): "you"
        case (false, true): "your friends"
        case (false, false): nil
        }
        var line = ""
        if total > 0 {
            if let subject { line = "\(count(shown.count)) species spotted by \(subject) · \(count(total)) total" }
            else if let localList { line = "\(count(localList.count)) local species · \(count(total)) total" }
            else { line = "\(count(total)) species" }
        }
        let note: String? = switch (i.spottedOnly, friendsOnly) {
        case (true, true): "Spotted by you or a friend, anywhere."
        case (true, false): "Every species you’ve spotted, anywhere."
        case (false, true): i.friendCount > 0 ? "Every species a friend has shared, anywhere. They share only the bird and the last day seen."
                                              : "No friend has shared yet. Add friends in Settings › Account."
        case (false, false): i.local == nil ? (i.localNote ?? "All species: no location to narrow the list.") : nil
        }
        return Scope(shown: shown, line: line, note: note,
                     noteIsInfo: i.spottedOnly || (friendsOnly && i.friendCount > 0),
                     spottedCount: total > 0 ? String(i.all.filter { i.spotted.contains($0.scientific) }.count) : "",
                     friendsCount: total > 0 && i.friendsAvailable ? String(i.all.filter { i.friendSpecies.contains($0.scientific) }.count) : "",
                     friendsOnly: friendsOnly)
    }
}

/// The species that live near the phone at any time of year: the location model's best week of 48, per class, at
/// BirdNET's 0.03 (the web app's local list). Worked out again only after moving more than 25 km or switching model.
@Observable
final class LocalSpecies {
    static let shared = LocalSpecies()
    static let recomputeKm = 25.0

    /// The local classes of the running model; nil until worked out (or with no location).
    private(set) var indices: Set<Int>?
    private(set) var working = false
    @ObservationIgnored private var basis: (latitude: Double, longitude: Double, model: String)?

    func update(latitude: Double, longitude: Double) async {
        let model = BirdModelHost.shared.choice.rawValue
        if let b = basis, b.model == model, Self.km(b.latitude, b.longitude, latitude, longitude) <= Self.recomputeKm { return }
        guard !working else { return }
        if basis?.model != model { indices = nil } // Another model's classes: not these.
        working = true
        defer { working = false }
        let weeks = try? await BirdModelHost.shared.run { c in
            try (1...48).map { try c.locationConfidences(latitude: latitude, longitude: longitude, week: $0) }
        }
        guard let weeks, !weeks.isEmpty else { return }
        indices = SpeciesList.localIndices(SpeciesList.maxOverWeeks(weeks))
        basis = (latitude, longitude, model)
    }

    /// Great-circle distance in km (`haversineKm`).
    nonisolated static func km(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6371.0, rad = Double.pi / 180
        let dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad
        let a = pow(sin(dLat / 2), 2) + cos(lat1 * rad) * cos(lat2 * rad) * pow(sin(dLon / 2), 2)
        return 2 * r * asin(min(1, a.squareRoot()))
    }
}
