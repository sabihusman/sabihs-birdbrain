import CoreLocation
import Foundation

/// The birds' year at one place (DECISIONS.md #217): the location model asked for all 48 BirdNET weeks, and from each
/// bird's curve when it comes and goes. Weeks here are 0–47 (BirdNET's 1–48 less one).
nonisolated struct SeasonYear: Equatable, Sendable {
    static let weeks = 48

    /// A stretch of the year a bird is expected for; it can run over New Year.
    struct Stay: Equatable, Sendable {
        let start: Int, length: Int
        /// The first week it is no longer expected.
        var end: Int { (start + length) % SeasonYear.weeks }

        func contains(_ week: Int) -> Bool { SeasonYear.ahead(from: start, to: week) < length }
    }

    struct Bird: Equatable, Sendable, Identifiable {
        let scientific: String, common: String
        /// The location model's score for each week.
        let curve: [Float]
        let stays: [Stay]
        var id: String { scientific }

        func isHere(_ week: Int) -> Bool { stays.contains { $0.contains(week) } }
    }

    /// A bird's next coming or going, seen from a week.
    struct Move: Equatable, Sendable, Identifiable {
        let bird: Bird
        let week: Int
        /// Weeks from the week asked about (0: that week).
        let ahead: Int
        /// The other end: when an arriving bird leaves, when a leaving one is back.
        let until: Int
        var id: String { bird.scientific }
    }

    /// A bird expected in some week, visitor or not, and the weeks it is here.
    struct Local: Equatable, Sendable {
        let scientific: String, common: String
        let curve: [Float]
        let present: [Bool]
    }

    /// Birds that come and go, by name.
    let birds: [Bird]
    let locals: [Local]
    /// How many birds to expect each week: the tree's number (#216).
    let counts: [Int]
    /// Birds expected every week of the year.
    let allYear: Int

    // MARK: From the model's scores

    /// `scores`: the 48 weeks' scores, in `species`' order. `level`: the score a bird counts as expected from (the
    /// tree's). A bird comes and goes when its score rises well over that (1.6 times) and falls well under it (0.6),
    /// so one that hovers around the line is not said to arrive. When it does is `stays(of:level:)`.
    static func build(_ scores: [[Float]], species: [Species], level: Float = TreeOfVoices.likely,
                      rename: (Species) -> Species = { $0 }) -> SeasonYear {
        var curves: [String: (common: String, curve: [Float])] = [:]
        for s in species where s.isBird {
            let curve = scores.map { s.index < $0.count ? $0[s.index] : 0 }
            guard let peak = curve.max(), peak >= level else { continue }
            let now = rename(s)
            // Two of V2.4's birds can be one in V3.0: the higher score each week.
            curves[now.scientific] = (now.common, curves[now.scientific].map { zip($0.curve, curve).map { max($0, $1) } } ?? curve)
        }
        let birds = curves.compactMap { name, bird -> Bird? in
            guard bird.curve.max()! >= level * 1.6, bird.curve.min()! <= level * 0.6 else { return nil }
            let stays = stays(of: bird.curve, level: level)
            return stays.isEmpty ? nil : Bird(scientific: name, common: bird.common, curve: bird.curve, stays: stays)
        }
        let locals = curves.map { Local(scientific: $0, common: $1.common, curve: $1.curve, present: present(of: $1.curve, level: level)) }
            .sorted { $0.scientific < $1.scientific }
        return SeasonYear(birds: birds.sorted { ($0.common, $0.scientific) < ($1.common, $1.scientific) },
                          locals: locals,
                          counts: scores.indices.map { w in locals.count { $0.present[w] } },
                          allYear: locals.count { $0.present.allSatisfy(\.self) })
    }

    /// The birds to expect in a week, most likely first: the tree of voices' pale birds (#216, #236).
    func expected(_ week: Int) -> [TreeOfVoices.Expected] {
        locals.filter { $0.present[week] }
            .sorted { ($1.curve[week], $0.scientific) < ($0.curve[week], $1.scientific) }
            .map { .init(scientific: $0.scientific, common: $0.common, chance: $0.curve[week]) }
    }

    /// A bird is here while its score is near its own best: the model blurs the seasons, most of all in autumn, and in
    /// some places more than others. In Chicago a Barn Swallow, gone by early October, still scores 64% in mid-November.
    /// Seven tenths of the best was much closer to real sightings and no worse than 25% in Iowa, where the model is sharp (DECISIONS.md #235).
    static let ofBest: Float = 0.7
    /// Between two stays the score falls under this much of the best; a shallower dip (a breeding bird gone quiet in
    /// July) is not a bird that left.
    static let dip: Float = 0.6

    /// The weeks a bird with this curve is here, never while it scores under `level`.
    static func present(of curve: [Float], level: Float = TreeOfVoices.likely) -> [Bool] {
        guard let best = curve.max(), best >= level else { return curve.map { _ in false } }
        let n = curve.count, line = max(level, best * ofBest), away = max(level, best * dip)
        var present = curve.map { $0 >= line }
        for start in 0..<n where !present[start] && present[(start + n - 1) % n] {
            let gap = (0..<n).map { (start + $0) % n }.prefix { !present[$0] }
            if gap.allSatisfy({ curve[$0] >= away }) { for w in gap { present[w] = true } }
        }
        return present
    }

    static func stays(of curve: [Float], level: Float = TreeOfVoices.likely) -> [Stay] { stays(present(of: curve, level: level)) }

    /// The stretches of a year (a ring: December runs into January), after closing gaps of one week and dropping stays
    /// of one. None when it is there every week or never.
    static func stays(_ present: [Bool]) -> [Stay] {
        let n = present.count
        let closed = present.indices.map { present[$0] || (present[($0 + n - 1) % n] && present[($0 + 1) % n]) }
        let kept = closed.indices.map { closed[$0] && (closed[($0 + n - 1) % n] || closed[($0 + 1) % n]) }
        return kept.indices.filter { kept[$0] && !kept[($0 + n - 1) % n] }.map { start in
            Stay(start: start, length: (0..<n).first { !kept[(start + $0) % n] }!)
        }
    }

    // MARK: Who is next

    /// Weeks forward from one week to another, 0–47.
    static func ahead(from: Int, to: Int) -> Int { ((to - from) % weeks + weeks) % weeks }

    /// Birds not here just before `week`, soonest back first, that week's own arrivals included.
    func arriving(from week: Int) -> [Move] { moves(from: week, here: false) }

    /// Birds here just before `week`, soonest gone first.
    func leaving(from week: Int) -> [Move] { moves(from: week, here: true) }

    private func moves(from week: Int, here: Bool) -> [Move] {
        let before = Self.ahead(from: 1, to: week)
        return birds.filter { $0.isHere(before) == here }.compactMap { bird -> Move? in
            func next(_ days: [Int], after w: Int) -> Int? { days.min { Self.ahead(from: w, to: $0) < Self.ahead(from: w, to: $1) } }
            let starts = bird.stays.map(\.start), ends = bird.stays.map(\.end)
            guard let turn = next(here ? ends : starts, after: week), let until = next(here ? starts : ends, after: turn) else { return nil }
            return Move(bird: bird, week: turn, ahead: Self.ahead(from: week, to: turn), until: until)
        }
        // In one week, the likeliest bird of the year first.
        .sorted { ($0.ahead, -$0.bird.curve.max()!, $0.bird.common) < ($1.ahead, -$1.bird.curve.max()!, $1.bird.common) }
    }

    /// Moves of the same week together.
    static func grouped(_ moves: [Move]) -> [(week: Int, ahead: Int, moves: [Move])] {
        var out: [(week: Int, ahead: Int, moves: [Move])] = []
        for m in moves {
            if out.last?.week == m.week { out[out.count - 1].moves.append(m) } else { out.append((m.week, m.ahead, [m])) }
        }
        return out
    }

    // MARK: Words

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// "early April", "mid-April", "late April", "the end of April": a BirdNET week is a quarter of a month.
    static func when(_ week: Int) -> String {
        let month = months[week / 4]
        return switch week % 4 {
        case 0: "early \(month)"
        case 1: "mid-\(month)"
        case 2: "late \(month)"
        default: "the end of \(month)"
        }
    }

    static func capitalised(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// "in 5 weeks", then whole months: a BirdNET week is 7 or 8 days, four to a month.
    static func distance(_ ahead: Int) -> String {
        switch ahead {
        case 0: "this week"
        case 1: "next week"
        case 2...8: "in \(ahead) weeks"
        default: "in \(Int((Double(ahead) / 4).rounded())) months"
        }
    }

    /// "Mostly gone by", not "Stays until": the model runs late in autumn, so many birds leave before the date (DECISIONS.md #235).
    static func line(_ m: Move, arriving: Bool) -> String {
        arriving ? "Mostly gone by \(when(m.until))" : "Back \(m.until % 4 == 3 ? "at" : "in") \(when(m.until))"
    }
}

/// Works the year out for a place, once per place, model and visit.
@Observable
final class SeasonModel {
    static let shared = SeasonModel()

    private(set) var year: SeasonYear?
    private(set) var failed = false
    @ObservationIgnored private var place: CLLocation?
    @ObservationIgnored private var tag: String?

    /// The year at a place; nil when it could not be worked out or the caller gave up.
    @discardableResult
    func load(at here: CLLocation, host: BirdModelHost = .shared) async -> SeasonYear? {
        failed = false
        do {
            let model = try await host.load()
            let tag = host.tag
            if let year, self.tag == tag, let place, place.distance(from: here) < 1000 { return year }
            if let place, place.distance(from: here) >= 1000 { year = nil } // not another town's birds meanwhile
            let lat = here.coordinate.latitude, lon = here.coordinate.longitude
            var scores: [[Float]] = []
            // A week at a time, so a listen's windows get their turn in between.
            for week in 1...SeasonYear.weeks {
                scores.append(try await host.run { try $0.locationConfidences(latitude: lat, longitude: lon, week: week) })
                try Task.checkCancellation()
            }
            guard host.tag == tag, scores.allSatisfy({ $0.count == scores[0].count }) else { throw CancellationError() }
            let species = model.species, all = scores
            let level = TreeOfVoices.likely
            let built = await Task.detached { SeasonYear.build(all, species: species, level: level, rename: { BirdNames.v3($0) }) }.value
            try Task.checkCancellation()
            (year, place, self.tag) = (built, here, tag)
            return built
        } catch {
            if !Task.isCancelled { failed = true }
            return nil
        }
    }
}
