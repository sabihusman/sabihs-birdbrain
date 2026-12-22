import Foundation
import SwiftData

/// One bird, one name: every bird the iPhone keeps is saved under BirdNET+ V3.0's name, whichever model heard it
/// (DECISIONS.md #193; Sabih: "go with V3.0 bird names"). V3.0 renamed or merged 297 of V2.4's birds ("Accipiter
/// cooperii" is "Astur cooperii"; Lesser and Hoary Redpoll are one "Redpoll"), so a bird heard with V2.4 is stored
/// under V3.0's name and appears once in Sightings, Species, the map and the bird list. The table is the web app's
/// `v24-names.json` (`WebImport.Names`).
nonisolated enum BirdNames {
    /// The bundled table; nil only if the app was built without the model files.
    static let shared: WebImport.Names? = try? WebImport.Names.bundled()

    /// `species` under V3.0's name; unchanged when V3.0 did not rename it.
    static func v3(_ species: Species, names: WebImport.Names? = shared) -> Species {
        guard let names else { return species }
        // A bird V3.0 kept the scientific name of can still have another English one ("Common Redpoll" → "Redpoll").
        let now = names.v24ToV3[species.scientific] ?? species.scientific
        let common = names.v3Common[now] ?? species.common
        guard now != species.scientific || common != species.common else { return species }
        return Species(index: species.index, scientific: now, common: common, isBird: species.isBird, group: species.group)
    }

    /// Set once every bird saved before has been renamed ("…done.2": English names too, #197).
    static let renamedKey = "birdbrain.names.v3.done.2"
}

extension SightingStore {
    /// Renames every saved detection, sighting and species clip still under a V2.4 name to V3.0's. When two clips meet
    /// under one name (a merge), the more confident is kept, as `offerClip` would. Returns how many records changed.
    @discardableResult
    func renameToV3(names: WebImport.Names? = BirdNames.shared) throws -> Int {
        guard let names else { return 0 }
        let old = Set(names.v24ToV3.keys)
        var changed = 0
        func newName(_ scientific: String) -> (String, String)? {
            guard old.contains(scientific), let now = names.v24ToV3[scientific] else { return nil }
            return (now, names.v3Common[now] ?? "")
        }
        /// Same scientific name, V2.4’s English one ("Common Redpoll"): V3.0’s instead ("Redpoll").
        func newCommon(_ scientific: String, _ common: String) -> String? {
            guard !old.contains(scientific), let now = names.v3Common[scientific], now != common else { return nil }
            return now
        }
        for d in try context.fetch(FetchDescriptor<DetectionRecord>()) {
            if let common = newCommon(d.scientific, d.common) { d.common = common; changed += 1; continue }
            guard let (now, common) = newName(d.scientific) else { continue }
            d.scientific = now
            if !common.isEmpty { d.common = common }
            changed += 1
        }
        for s in try context.fetch(FetchDescriptor<SightingRecord>()) {
            if let common = newCommon(s.scientific, s.common) { s.common = common; changed += 1; continue }
            guard let (now, common) = newName(s.scientific) else { continue }
            s.scientific = now
            if !common.isEmpty { s.common = common }
            changed += 1
        }
        let clips = try context.fetch(FetchDescriptor<SpeciesClipRecord>())
        for c in clips { if let common = newCommon(c.scientific, c.common) { c.common = common; changed += 1 } }
        var kept = Dictionary(clips.filter { !old.contains($0.scientific) }.map { ($0.scientific, $0) }, uniquingKeysWith: { a, _ in a })
        for c in clips.filter({ old.contains($0.scientific) }).sorted(by: { $0.confidence > $1.confidence }) {
            guard let (now, common) = newName(c.scientific) else { continue }
            changed += 1
            if let other = kept[now] {
                let loser = Clips.shouldReplace(existing: other.confidence, candidate: c.confidence) ? other : c
                try? FileManager.default.removeItem(at: loser.fileURL)
                context.delete(loser)
                if loser === other { kept[now] = nil } else { continue }
            }
            try context.save() // The loser is gone before its name is taken.
            c.scientific = now
            if !common.isEmpty { c.common = common }
            kept[now] = c
        }
        try context.save()
        return changed
    }

    /// Runs `renameToV3` once per phone.
    func renameToV3Once(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: BirdNames.renamedKey) else { return }
        if (try? renameToV3()) != nil { defaults.set(true, forKey: BirdNames.renamedKey) }
    }
}
