import CoreLocation
import Foundation
import ONNXSession

/// BirdNET+ V3.0's location model asked about many places at once (DECISIONS.md #218). It has a session and a queue of
/// its own, so a listen's windows never wait for the map. The map always uses V3.0: every bird the app keeps is under
/// V3.0's name, whichever model listens.
nonisolated final class FlywayScorer: @unchecked Sendable {
    struct Ask: Sendable {
        let latitude: Double, longitude: Double
        /// BirdNET's week, 1–48.
        let week: Int
    }

    static let batch = 256
    /// The app's birds the location model knows, and each one's row in its answer.
    let species: [Species]
    let row: [String: Int]
    private let session: OnnxSession
    private let queue = DispatchQueue(label: "Birdbrain.flyway", qos: .utility)

    init(bundle: Bundle = .main) throws {
        func url(_ name: String, _ type: String) throws -> URL {
            guard let u = bundle.url(forResource: name, withExtension: type) else { throw ModelLoadError.missing("\(name).\(type)") }
            return u
        }
        let list = try Species.v3List(labelsJSON: Data(contentsOf: url(BirdNETV3Classifier.labelsName, "json")))
        species = list.species.filter { $0.isBird && list.geoIndex[$0.index] >= 0 }
        row = Dictionary(species.map { ($0.scientific, list.geoIndex[$0.index]) }, uniquingKeysWith: { a, _ in a })
        session = try OnnxSession(modelPath: url(BirdNETV3Classifier.locationModelName, "onnx").path, threads: 2)
    }

    /// The scores of the model's `rows` for each ask: one array per row, in the asks' order.
    func scores(_ asks: [Ask], rows: [Int]) async throws -> [[Float]] {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                done.resume(with: Result {
                    var out = [[Float]](repeating: [Float](repeating: 0, count: asks.count), count: rows.count)
                    for from in stride(from: 0, to: asks.count, by: Self.batch) {
                        let part = asks[from..<min(asks.count, from + Self.batch)]
                        let all = try self.session.run(input: "input", data: part.flatMap { [Float($0.latitude), Float($0.longitude), Float($0.week)] },
                                                       shape: [Int64(part.count), 3], output: "probabilities")
                        let classes = all.count / part.count
                        all.withUnsafeBufferPointer { s in
                            for (r, row) in rows.enumerated() {
                                out[r].withUnsafeMutableBufferPointer { o in
                                    for p in 0..<part.count { o[from + p] = s[p * classes + row] }
                                }
                            }
                        }
                    }
                    return out
                })
            }
        }
    }
}

/// A bird's year over the map: its score at every dot, as 0–255, for each frame worked out so far.
nonisolated struct FlywayTrack: Equatable, Sendable {
    /// Every other BirdNET week; the weeks between are drawn from their neighbours.
    static let frames = 24
    static let weeksPerFrame = SeasonYear.weeks / frames
    static let level = UInt8(TreeOfVoices.likely * 255)

    var scores: [Int: [UInt8]] = [:]

    /// The order frames are worked out in: this week's first, then the year ever more finely.
    static func order(from now: Int) -> [Int] {
        var out: [Int] = []
        for step in [8, 4, 2, 1] {
            for f in stride(from: now, to: now + frames, by: step) where !out.contains(f % frames) { out.append(f % frames) }
        }
        return out
    }

    /// Enough of the year to play it: every other frame.
    static func playable(_ done: some Collection<Int>, from now: Int) -> Bool {
        let done = Set(done)
        return order(from: now).prefix(frames / 2).allSatisfy(done.contains)
    }

    /// The scores at `week` (0–47, with fractions), between the nearest frames on either side.
    func values(at week: Double) -> [UInt8]? {
        guard !scores.isEmpty else { return nil }
        let n = Self.frames, at = (week / Double(Self.weeksPerFrame)).truncatingRemainder(dividingBy: Double(n))
        let floor = Int(at)
        let back = (0..<n).first { scores[(floor - $0 + n) % n] != nil }!
        let ahead = (1...n).first { scores[(floor + $0) % n] != nil }!
        let a = scores[(floor - back + n) % n]!, b = scores[(floor + ahead) % n]!
        let t = (at - Double(floor) + Double(back)) / Double(ahead + back)
        guard t > 0.001, a != b else { return a }
        let q = Int(t * 256)
        return zip(a, b).map { UInt8((Int($0) * (256 - q) + Int($1) * q) >> 8) }
    }
}

/// Where a bird is, seen from the listener's place, in words.
nonisolated enum FlywayWords {
    static let directions = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]

    static func direction(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> String {
        let rad = Double.pi / 180, d = (b.longitude - a.longitude) * rad
        let y = sin(d) * cos(b.latitude * rad)
        let x = cos(a.latitude * rad) * sin(b.latitude * rad) - sin(a.latitude * rad) * cos(b.latitude * rad) * cos(d)
        return directions[(Int((atan2(y, x) / rad / 45).rounded()) + 8) % 8]
    }

    /// "650 miles", to the nearest 50: the dots are 220 km apart.
    static func distance(_ km: Double, metric: Bool) -> String {
        let value = metric ? km : km / 1.609344
        return "\(max(50, Int((value / 50).rounded()) * 50).formatted()) \(metric ? "km" : "miles")"
    }

    /// Whether it is at the listener's place that week, by the dates `here` gives.
    static func isHere(_ curve: [Float], week: Int, level: Float = TreeOfVoices.likely) -> Bool {
        let present = SeasonYear.present(of: curve, level: level)
        return present.allSatisfy(\.self) || SeasonYear.stays(present).contains { $0.contains(week) }
    }

    /// Its comings and goings at the listener's place, with the calendar's dates.
    static func here(_ curve: [Float], week: Int, level: Float = TreeOfVoices.likely) -> String {
        let present = SeasonYear.present(of: curve, level: level)
        if present.allSatisfy(\.self) { return "Near you all year" }
        let stays = SeasonYear.stays(present)
        func on(_ w: Int) -> String { "\(w % 4 == 3 ? "at" : "in") \(SeasonYear.when(w))" }
        if let stay = stays.first(where: { $0.contains(week) }) { return "Near you, mostly gone by \(SeasonYear.when(stay.end))" }
        guard let next = stays.map(\.start).min(by: { SeasonYear.ahead(from: week, to: $0) < SeasonYear.ahead(from: week, to: $1) }) else {
            return "Not expected near you"
        }
        return "Reaches you \(on(next))"
    }

    /// Where the middle of its range is: "The middle of its range is about 1,900 miles south". Not the nearest place:
    /// a few stragglers can be close by (orioles winter at feeders in New England) while the rest are far away.
    static func middle(_ values: [UInt8], map: FlywayMap, home: CLLocationCoordinate2D, metric: Bool,
                       level: UInt8 = FlywayTrack.level) -> String {
        var x = 0.0, y = 0.0, sum = 0.0
        for (value, dot) in zip(values, map.dots) where value >= level {
            x += dot.x * Double(value); y += dot.y * Double(value); sum += Double(value)
        }
        guard sum > 0 else { return "Not expected anywhere in the Americas" }
        let p = FlywayMap.place(x: x / sum, y: y / sum, latitude: map.latitude, longitude: map.longitude)
        let km = FlywayMap.distance(home.latitude, home.longitude, p.latitude, p.longitude)
        guard km > 300 else { return "You are in the middle of its range" }
        let to = CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)
        return "The middle of its range is about \(distance(km, metric: metric)) \(direction(from: home, to: to))"
    }
}

/// Works out the map's year for the birds that visit the listener's place, and any other bird asked for.
@Observable
final class FlywayModel {
    static let shared = FlywayModel()

    /// The place's year by V3.0, nil without a place the map covers.
    private(set) var year: SeasonYear?
    /// Each tracked bird's 48 weeks at the listener's place.
    private(set) var curves: [String: [Float]] = [:]
    private(set) var tracks: [String: FlywayTrack] = [:]
    private(set) var home: CLLocationCoordinate2D?
    private(set) var failed = false
    /// Birds asked for that the location model has no answer for.
    private(set) var unknown: Set<String> = []
    /// Every bird the map can show, once `prepareSearch` has run (#222).
    private(set) var search: FlywaySearch?
    /// The birds expected at the listener's place in some week of the year.
    private(set) var near: Set<String> = []
    @ObservationIgnored private var scorer: Task<FlywayScorer, Error>?

    private func loadScorer() async throws -> FlywayScorer {
        let task = scorer ?? Task.detached { try FlywayScorer() }
        scorer = task
        do { return try await task.value } catch { scorer = nil; throw error }
    }

    func prepareSearch() async {
        guard search == nil, let model = try? await loadScorer() else { return }
        search = await Task.detached {
            // Without V2.4's list only its American names are missing.
            let old = Bundle.main.url(forResource: "labels", withExtension: "json")
                .flatMap { try? Species.list(labelsJSON: Data(contentsOf: $0)) } ?? []
            return FlywaySearch(model.species, old: old, renamed: BirdNames.shared?.v24ToV3 ?? [:])
        }.value
    }

    /// `asked`: birds to show besides the place's visitors.
    func load(_ asked: [Species], at place: CLLocation?, now: Int) async {
        failed = false
        do {
            guard let map = FlywayMap.shared else { throw CancellationError() }
            let model = try await loadScorer()

            let here = place?.coordinate
            let covered = here.map { map.covers(latitude: $0.latitude, longitude: $0.longitude) } ?? false
            let moved = home.map { old in !covered || FlywayMap.distance(old.latitude, old.longitude, here!.latitude, here!.longitude) >= 1 } ?? covered
            if moved {
                // The place, its year and its curves change together at the end: a load given up half-way (a newer fix
                // arrived) leaves nothing that looks finished.
                year = nil; curves = [:]; near = []; home = nil
                if covered, let here {
                    let asks = (1...SeasonYear.weeks).map { FlywayScorer.Ask(latitude: here.latitude, longitude: here.longitude, week: $0) }
                    let birds = model.species
                    let scores = try await model.scores(asks, rows: birds.map { model.row[$0.scientific]! })
                    let (built, all) = await Task.detached {
                        // By week, then by bird, as SeasonYear reads them.
                        let weeks = asks.indices.map { w in scores.map { $0[w] } }
                        let numbered = birds.enumerated().map { Species(index: $0, scientific: $1.scientific, common: $1.common, isBird: true, group: $1.group) }
                        return (SeasonYear.build(weeks, species: numbered), Dictionary(zip(birds.map(\.scientific), scores), uniquingKeysWith: { a, _ in a }))
                    }.value
                    try Task.checkCancellation()
                    (year, curves, home) = (built, all, here)
                    near = Set(all.filter { $0.value.contains { $0 >= TreeOfVoices.likely } }.keys)
                }
            }
            var wanted = Set(year?.birds.map(\.scientific) ?? [])
            for bird in asked { if model.row[bird.scientific] == nil { unknown.insert(bird.scientific) } else { wanted.insert(bird.scientific) } }
            for name in wanted where tracks[name] == nil { tracks[name] = FlywayTrack() }
            // The model answers for every bird at once, so a frame costs the same for one bird as for all: each frame is
            // asked for the birds that still lack it, and a bird added later leaves the others' years as they are.
            for frame in FlywayTrack.order(from: now / FlywayTrack.weeksPerFrame) {
                let names = tracks.filter { $0.value.scores[frame] == nil }.map(\.key), rows = names.map { model.row[$0]! }
                guard !names.isEmpty else { continue }
                let week = frame * FlywayTrack.weeksPerFrame + 1
                let scores = try await model.scores(map.dots.map { .init(latitude: $0.latitude, longitude: $0.longitude, week: week) }, rows: rows)
                try Task.checkCancellation()
                for (name, s) in zip(names, scores) { tracks[name]?.scores[frame] = s.map { UInt8(max(0, min(255, $0 * 255))) } }
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
