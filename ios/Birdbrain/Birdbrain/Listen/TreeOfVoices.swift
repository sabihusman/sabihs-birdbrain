import Foundation

/// The tree of voices (DECISIONS.md #216): which birds sit on Listen's tree. A pale bird is one the location model
/// expects here this week; it takes its colours when it is heard. Everything is worked out on the phone from the
/// location model's scores and today's sightings.
nonisolated enum TreeOfVoices {
    /// The location model's score a bird must reach to be expected at all; when it is here is worked out from its whole year
    /// (`SeasonYear.present`, #236). Well above the filter's 3%, which only asks "could it be here at all" (central Iowa: 80 birds
    /// in late December, 184 in early May).
    static let likely: Float = 0.25
    /// Places on the branches, and on the ground under the tree.
    static let branches = 12, ground = 2

    struct Expected: Equatable, Sendable {
        let scientific: String
        let common: String
        let chance: Float
    }

    struct Heard: Equatable, Sendable {
        let scientific: String
        let common: String
        var first: Date
        var last: Date
        var best: Double
    }

    /// A bird in its place: 0..<`branches` on the tree, then the ground.
    struct Perched: Equatable, Sendable, Identifiable {
        let spot: Int
        let scientific: String
        let common: String
        /// The location model's score; nil when it does not expect the bird (or there is no location).
        let chance: Float?
        let heard: Heard?
        var id: String { scientific }
    }

    /// Today's birds, first heard first: each bird's sightings since `dayStart` as one.
    static func heard(_ sightings: [(scientific: String, common: String, first: Date, last: Date, best: Double)],
                      since dayStart: Date, nonBirds: Set<String> = []) -> [Heard] {
        var birds: [String: Heard] = [:]
        for s in sightings where s.last >= dayStart && !nonBirds.contains(s.scientific) && s.scientific != s.common {
            let first = max(s.first, dayStart)
            if var b = birds[s.scientific] {
                b.first = min(b.first, first)
                b.last = max(b.last, s.last)
                b.best = max(b.best, s.best)
                birds[s.scientific] = b
            } else {
                birds[s.scientific] = Heard(scientific: s.scientific, common: s.common, first: first, last: s.last, best: s.best)
            }
        }
        return birds.values.sorted { ($0.first, $0.scientific) < ($1.first, $1.scientific) }
    }

    /// Who sits where. `day` ("2026-12-29") picks which of the expected birds come today: two in three from the
    /// surest, the rest from further down the list, so the tree is not the same crow and jay every morning. A heard
    /// bird that was not on the tree takes the least likely pale bird's place; the others never move.
    static func perched(expected: [Expected], heard: [Heard], day: String) -> [Perched] {
        func side(_ onGround: Bool, _ count: Int, from start: Int) -> [Perched] {
            let pool = expected.filter { BirdShape.of($0.common).onGround == onGround }
            var spots: [(scientific: String, common: String, chance: Float?, heard: Heard?)] =
                pick(pool, count: count, day: day).map { ($0.scientific, $0.common, $0.chance, nil) }
            for h in heard where BirdShape.of(h.common).onGround == onGround {
                if let i = spots.firstIndex(where: { $0.scientific == h.scientific }) {
                    spots[i].heard = h
                    continue
                }
                let bird = (h.scientific, h.common, expected.first { $0.scientific == h.scientific }?.chance, Optional(h))
                if spots.count < count {
                    spots.append(bird)
                } else if let i = spots.indices.filter({ spots[$0].heard == nil }).min(by: { spots[$0].chance ?? 0 < spots[$1].chance ?? 0 }) {
                    spots[i] = bird
                } else if let i = spots.indices.min(by: { spots[$0].heard!.first < spots[$1].heard!.first }) {
                    spots[i] = bird // Every bird here was heard: the newest takes the oldest's place.
                }
            }
            return spots.enumerated().map {
                Perched(spot: start + $0.offset, scientific: $0.element.scientific, common: $0.element.common,
                        chance: $0.element.chance, heard: $0.element.heard)
            }
        }
        return side(false, branches, from: 0) + side(true, ground, from: branches)
    }

    private static func pick(_ pool: [Expected], count: Int, day: String) -> [Expected] {
        func shuffled(_ birds: ArraySlice<Expected>) -> [Expected] {
            birds.map { (SpeciesColor.hash(day + $0.scientific), $0) }
                .sorted { ($0.0, $0.1.scientific) < ($1.0, $1.1.scientific) }.map(\.1)
        }
        let sure = (count * 2 + 2) / 3
        let surest = shuffled(pool.prefix(sure * 3))
        var out = Array(surest.prefix(sure)) + shuffled(pool.dropFirst(sure * 3)).prefix(count - sure)
        out += surest.dropFirst(sure).prefix(count - out.count)
        return out
    }

    // MARK: Words

    /// The tree's heading, and the smaller line under it. In plain words since #239 ("No voices yet. 81 expected." was confusing).
    static func headline(heard: Int, expected: Int) -> (String, String?) {
        let birds = switch heard {
        case 0: "No birds\nheard today"
        case 1: "1 bird\nheard today"
        default: "\(heard) birds\nheard today"
        }
        return (birds, expected > 0 ? "\(expected) \(expected == 1 ? "kind" : "kinds") likely nearby" : nil)
    }

    /// Over the name on the card of a bird not heard today, so it is never taken for a find (#239).
    static func label(_ bird: Perched) -> String? { bird.heard == nil ? "Not heard today · Listen for it" : nil }

    /// How common a bird is here now, in words: a percentage read as if the app had heard it (#239).
    static func likelyText(_ chance: Float) -> String {
        chance >= 0.7 ? "Very likely nearby this week." : "It may be nearby this week."
    }

    /// The card's line under the name; a bird heard today has `best` under it.
    static func line(_ bird: Perched, calling: Bool, everHeard: Bool) -> String {
        if let h = bird.heard {
            return calling ? "Calling now" : "Heard today at \(h.last.formatted(date: .omitted, time: .shortened))"
        }
        return [bird.chance.map(likelyText), everHeard ? nil : "New to your list."].compactMap(\.self).joined(separator: " ")
    }

    /// "best 84%", beside "How sure is it?" (#226); nil: not heard today.
    static func best(_ bird: Perched) -> String? { bird.heard.map { "best \(Int(($0.best * 100).rounded()))%" } }

    // MARK: Season

    /// What the tree wears, by month and hemisphere; near the equator it is always in leaf.
    enum Season: Sendable {
        case spring, summer, autumn, winter

        static func of(month: Int, latitude: Double?) -> Season {
            let lat = latitude ?? 45
            if abs(lat) < 23.5 { return .summer }
            let m = lat < 0 ? (month + 5) % 12 + 1 : month
            return switch m {
            case 3...5: .spring
            case 6...8: .summer
            case 9...11: .autumn
            default: .winter
            }
        }
    }
}

/// The few outlines the tree draws birds with, chosen by the last word of the English name.
nonisolated enum BirdShape: Sendable {
    case songbird, woodpecker, raptor, owl, goose, duck, wader, shorebird

    /// Stands under the tree rather than on a branch.
    var onGround: Bool { [.goose, .duck, .wader, .shorebird].contains(self) }

    static func of(_ common: String) -> BirdShape {
        let last = common.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).last.map(String.init) ?? ""
        return words[last] ?? .songbird
    }

    private static let words: [String: BirdShape] = {
        var out: [String: BirdShape] = [:]
        for (shape, list) in [
            (BirdShape.owl, "owl owlet boobook"),
            (.raptor, "hawk eagle falcon kestrel harrier osprey merlin kite vulture buzzard goshawk sparrowhawk condor hobby caracara"),
            (.woodpecker, "woodpecker flicker sapsucker flameback piculet"),
            (.goose, "goose swan brant"),
            (.duck, "duck mallard teal wigeon shoveler pintail gadwall scaup merganser bufflehead goldeneye canvasback redhead pochard "
                + "scoter eider smew shelduck pelican coot grebe loon moorhen gallinule cormorant"),
            (.wader, "heron egret crane stork ibis bittern spoonbill flamingo stilt avocet"),
            (.shorebird, "killdeer plover sandpiper snipe woodcock yellowlegs curlew godwit dunlin sora rail gull tern lapwing dotterel "
                + "turkey pheasant quail bobwhite partridge grouse chicken junglefowl lark pipit whimbrel redshank greenshank knot willet dowitcher phalarope sanderling turnstone"),
        ] as [(BirdShape, String)] {
            for w in list.split(separator: " ") { out[String(w)] = shape }
        }
        return out
    }()
}
