import Foundation

/// One class of a BirdNET model's output: `parseLabels` / `parseV3Labels` in the web app's `src/model/labels.ts`.
nonisolated struct Species: Sendable, Identifiable, Hashable {
    /// Index into the model's output.
    let index: Int
    let scientific: String
    let common: String
    /// False for non-bird classes: V2.4's "Dog", "Engine", "Noise", …; V3.0's frogs, insects, mammals and sounds.
    let isBird: Bool
    /// V3.0 only: the taxon group (Aves, Amphibia, Insecta, …, or Anthropogenic / Geophony / Music for sounds).
    let group: String?

    var id: Int { index }
    var color: SpeciesColor { SpeciesColor(scientificName: scientific) }

    /// V2.4's rule: a non-event class has the same two names.
    init(index: Int, scientific: String, common: String, isBird: Bool? = nil, group: String? = nil) {
        self.index = index
        self.scientific = scientific
        self.common = common
        self.isBird = isBird ?? (scientific != common)
        self.group = group
    }

    /// V2.4's list in model order, from `labels.json` ("Scientific name_Common name" per entry): the web app's own
    /// file, copied into the app by `ios/scripts/fetch-models.sh`.
    static func list(labelsJSON data: Data) throws -> [Species] {
        try JSONDecoder().decode([String].self, from: data).enumerated().map { index, label in
            guard let cut = label.firstIndex(of: "_") else {
                return Species(index: index, scientific: label, common: label)
            }
            return Species(index: index, scientific: String(label[..<cut]), common: String(label[label.index(after: cut)...]))
        }
    }

    /// V3.0's taxon groups for sounds rather than animals (gun, siren, music, …): the location model says nothing
    /// about them and they are never held back (`V3_SOUND_GROUPS` in `src/model/v3.ts`).
    static let v3SoundGroups: Set<String> = ["Anthropogenic", "Geophony", "Music"]

    /// V3.0's list from the web app's `public/models/birdnet-v3.0/labels.json` (`{"classes": [[scientific, common,
    /// group, geoIndex], …]}`), with each class's row in the location model's output (-1 when it has none).
    static func v3List(labelsJSON data: Data) throws -> (species: [Species], geoIndex: [Int]) {
        struct File: Decodable { let classes: [Row] }
        struct Row: Decodable {
            let scientific: String, common: String, group: String, geoIndex: Int
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                scientific = try c.decode(String.self)
                common = try c.decode(String.self)
                group = try c.decode(String.self)
                geoIndex = try c.decode(Int.self)
            }
        }
        let rows = try JSONDecoder().decode(File.self, from: data).classes
        let species = rows.enumerated().map { i, r in
            Species(index: i, scientific: r.scientific, common: r.common, isBird: r.group == "Aves", group: r.group)
        }
        return (species, rows.map(\.geoIndex))
    }
}
