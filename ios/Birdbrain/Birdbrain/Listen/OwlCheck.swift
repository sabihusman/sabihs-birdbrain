import Foundation

/// An owl counts while listening only when it is heard twice (DECISIONS.md #240): bedding, breathing and a humming room
/// gave lone 3 s matches of up to 95%. A calling owl calls again within minutes. The first match waits here; nothing is
/// shown or saved until a second one, at least a whole window later (closer ones share their sound), within ten minutes.
nonisolated struct OwlCheck {
    struct Match {
        let detection: Detection
        let time: Date
        let raw: [Float]
    }

    static let patience: TimeInterval = 10 * 60
    static let apart = TimeInterval(BirdNETAudio.windowSeconds)

    /// The match that waits, and the owl's last one, by scientific name.
    private var waiting: [String: Match] = [:]
    private var confirmed: [String: Date] = [:]

    static func isOwl(_ species: Species) -> Bool { species.isBird && BirdShape.of(species.common) == .owl }

    mutating func reset() { (waiting, confirmed) = ([:], [:]) }

    /// `found` without the owls heard only once, and the earlier matches those now heard again had waiting.
    mutating func check(_ found: [Detection], raw: [Float], at time: Date) -> (birds: [Detection], earlier: [Match]) {
        waiting = waiting.filter { time.timeIntervalSince($0.value.time) <= Self.patience }
        var earlier: [Match] = []
        let birds = found.filter { d in
            guard Self.isOwl(d.species) else { return true }
            let key = d.species.scientific
            if let last = confirmed[key], time.timeIntervalSince(last) <= Self.patience {
                confirmed[key] = time
                return true
            }
            guard let first = waiting[key] else {
                waiting[key] = Match(detection: d, time: time, raw: raw)
                return false
            }
            guard time.timeIntervalSince(first.time) >= Self.apart else { return false }
            waiting[key] = nil
            confirmed[key] = time
            earlier.append(first)
            return true
        }
        return (birds, earlier)
    }
}
