import Foundation

/// One class of BirdNET V2.4's output: `parseLabels` in the web app's `src/model/labels.ts`.
nonisolated struct Species: Sendable, Identifiable, Hashable {
    /// Index into the model's output.
    let index: Int
    let scientific: String
    let common: String

    var id: Int { index }
    /// False for BirdNET's non-event classes ("Dog", "Engine", "Noise", …), whose two names are the same.
    var isBird: Bool { scientific != common }
    var color: SpeciesColor { SpeciesColor(scientificName: scientific) }

    /// The species list in model order, from `labels.json` ("Scientific name_Common name" per entry): the web app's
    /// own file, copied into the app by `ios/scripts/fetch-models.sh`.
    static func list(labelsJSON data: Data) throws -> [Species] {
        try JSONDecoder().decode([String].self, from: data).enumerated().map { index, label in
            guard let cut = label.firstIndex(of: "_") else {
                return Species(index: index, scientific: label, common: label)
            }
            return Species(index: index, scientific: String(label[..<cut]), common: String(label[label.index(after: cut)...]))
        }
    }
}
