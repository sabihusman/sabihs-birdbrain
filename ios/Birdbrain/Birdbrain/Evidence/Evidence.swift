import Foundation

/// "How sure is it?" (DECISIONS.md #220): three witnesses for a bird, each on its own: the sound, the place and week,
/// and what people reported nearby. They are never mixed into one percentage: BirdNET's confidence, a location score and
/// a count of reports are not the same kind of number. Rules in words instead, and the doubts said out loud.
nonisolated struct Evidence: Equatable, Sendable {
    enum Stand: Equatable, Sendable { case yes, weak, no, unknown }

    /// The bird in one listen (or one recording).
    struct Sound: Equatable, Sendable {
        let best: Double
        /// 3 s windows it was heard in; two of them share half their sound.
        let windows: Int
        /// Separate times: more than 30 s of quiet between them.
        let times: Int

        var stand: Stand { (best >= 0.85 && windows >= 2) || (best >= 0.65 && windows >= 4) ? .yes : .weak }
    }

    /// eBird's answer through the server: how many places reported it, and the latest day ("2026-12-20").
    struct Reports: Decodable, Equatable, Sendable {
        let listed: Bool
        let places: Int
        let more: Bool
        let latest: String?
        let days: Int, km: Int
        let url: String

        var stand: Stand { !listed ? .unknown : places > 0 ? .yes : .no }
    }

    struct Doubt: Equatable, Sendable, Identifiable {
        enum Kind: Equatable, Sendable {
            /// A copycat was heard within ten minutes.
            case copied
            /// BirdNET heard a look-alike in the same windows.
            case rival
            /// Nothing heard, only good to know.
            case tip
        }
        let kind: Kind
        /// The other bird.
        let scientific: String
        let text: String
        var id: String { "\(kind)\(scientific)" }
    }

    let sound: Sound
    /// The location model's score for that place and week; nil without a place.
    let chance: Float?
    var reports: Reports?
    let doubts: [Doubt]
    /// From this score a bird is expected (it differs by model, #216).
    var likely: Float = TreeOfVoices.likely

    var place: Stand {
        guard let chance else { return .unknown }
        return chance >= likely ? .yes : chance >= Detections.locationThreshold ? .weak : .no
    }

    var realDoubts: Bool { doubts.contains { $0.kind != .tip } }

    // MARK: Words

    var headline: String {
        let reported = reports?.stand ?? .unknown
        if sound.stand == .weak { return sound.windows == 1 ? "Heard once so far" : "Not clear yet" }
        if place == .no { return "The sound fits, the place doesn’t" }
        if reported == .no { return "The sound fits, but nobody reported it" }
        let yes = [sound.stand, place, reported].filter { $0 == .yes }.count
        let base = yes == 3 ? "Three witnesses agree" : yes == 2 ? "Two witnesses agree"
            : place == .weak ? "The sound fits, and it could be here" : "Only the sound to go on"
        return realDoubts ? (yes >= 2 ? base + ", with one doubt" : "The sound fits, with a doubt") : base
    }

    /// What to do about it.
    var advice: String {
        if realDoubts { return "Try to see it, or listen on for more calls." }
        if sound.stand == .weak { return "A few more calls would settle it. Keep listening, or walk a little closer." }
        if place == .no { return "A recording playing nearby is a common cause. If you can see the bird, it is worth a photo." }
        if reports?.stand == .no { return "It may be the first one this month. A photo or a longer recording would help." }
        return place == .yes ? "This is about as sure as sound gets. Seeing it settles it." : "Seeing the bird would settle it."
    }

    /// Never "100%": an estimate is not a certainty.
    static func percent(_ v: Double) -> String { "\(min(99, Int((v * 100).rounded())))%" }

    var soundLine: String {
        let often = sound.windows == 1 ? "Heard once" : sound.times == 1 ? "Heard in \(sound.windows) windows in a row"
            : "Heard \(sound.times) separate times"
        return "\(often). \(sound.stand == .yes ? "A clear match." : "Not yet a clear match.")"
    }

    /// `when`: "this week", or "in early May" for an older sighting.
    func placeLine(when: String) -> String {
        switch place {
        case .yes: "Expected here \(when)."
        case .weak: "Possible here \(when), but not common."
        case .no: "Not usual here \(when)."
        case .unknown: "Without a location this can’t be checked."
        }
    }

    static func reportsLine(_ r: Reports, day: (String) -> String = Evidence.day) -> String {
        guard r.listed else { return "eBird knows this bird by another name, so this can’t be checked." }
        guard r.places > 0 else { return "No reports within \(r.km) km in the last \(r.days) days." }
        let places = r.more ? "\(r.places) or more places" : r.places == 1 ? "one place" : "\(r.places) places"
        return "Reported from \(places) within \(r.km) km" + (r.latest.map { ", last on \(day($0))." } ?? ".")
    }

    /// "2026-12-20" as "Dec 20".
    static func day(_ iso: String) -> String {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return iso }
        return d.formatted(.dateTime.month(.abbreviated).day())
    }

    // MARK: Doubts

    static let copyWindow: TimeInterval = 10 * 60
    static let rivalFloor: Float = 0.1

    /// `heard`: when each other bird called in the same listen. `rivals`: look-alikes BirdNET heard in this bird's own
    /// windows, with their best confidence. `here`: whether a bird can be here at all (unknown counts as yes).
    static func doubts(for scientific: String, calls: [ClosedRange<Date>], heard: [String: [ClosedRange<Date>]],
                       rivals: [String: Float], name: (String) -> String, here: (String) -> Bool) -> [Doubt] {
        var out: [Doubt] = []
        for m in SoundAlikes.mimics(of: scientific) {
            let apart = (heard[m.scientific] ?? []).flatMap { a in calls.map { b in gap(a, b) } }.min()
            if let apart, apart <= copyWindow {
                let when = apart < 5 ? "at the same time" : "within \(NightStory.length((apart / 60).rounded(.up) * 60)) of it"
                out.append(.init(kind: .copied, scientific: m.scientific, text: "\(m.plural) copy this bird’s call, and one was heard \(when)."))
            }
        }
        let alike = SoundAlikes.alike(scientific)
        for (other, tip) in alike {
            if let c = rivals[other], c >= rivalFloor {
                out.append(.init(kind: .rival, scientific: other,
                                 text: "BirdNET also heard a possible \(name(other)) in the same sound (\(percent(Double(c)))). \(tip)"))
            }
        }
        // Good to know, when nothing was heard: at most two, and only for birds that can be here.
        let tips = alike.filter { a in here(a.scientific) && !out.contains { $0.scientific == a.scientific } }
            .map { Doubt(kind: .tip, scientific: $0.scientific, text: "Sounds like a \(name($0.scientific)). \($0.tip)") }
            + SoundAlikes.mimics(of: scientific).filter { m in here(m.scientific) && !out.contains { $0.scientific == m.scientific } }
            .map { Doubt(kind: .tip, scientific: $0.scientific, text: "\($0.plural) sometimes copy this bird’s call.") }
        return out + tips.prefix(2)
    }

    /// Seconds between two stretches; 0 when they overlap.
    static func gap(_ a: ClosedRange<Date>, _ b: ClosedRange<Date>) -> TimeInterval {
        max(0, max(a.lowerBound.timeIntervalSince(b.upperBound), b.lowerBound.timeIntervalSince(a.upperBound)))
    }
}
