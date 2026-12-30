#if DEBUG
import SwiftData
import SwiftUI

/// Debug builds only, `-birdbrain.debugEvidence YES`: "How sure is it?" over a made-up listen kept in memory (Ithaca, New York): a
/// Red-shouldered Hawk with a Blue Jay calling just before it (`-birdbrain.debugEvidenceBird robin`: a plain robin).
struct EvidenceDemo: View {
    static var wanted: Bool { UserDefaults.standard.bool(forKey: "birdbrain.debugEvidence") }
    @State private var made = EvidenceDemo.make()

    var body: some View {
        NavigationStack { EvidencePage(sighting: made.sighting) }
            .modelContainer(made.store.context.container)
    }

    private static func make() -> (store: SightingStore, sighting: SightingRecord) {
        let store = try! SightingStore.inMemory(), now = Date.now
        func call(_ scientific: String, _ common: String, _ ago: TimeInterval, hits: Int, _ confidence: Double) -> SightingRecord {
            let d = DetectionRecord(time: now.addingTimeInterval(-ago), scientific: scientific, common: common, confidence: confidence,
                                    position: Position(latitude: 42.4, longitude: -76.5, accuracy: nil, fixTime: now), recordingId: nil, offsetSec: nil, sessionId: "demo", model: "v3.0")
            let s = SightingRecord(from: d)
            s.hits = hits
            store.context.insert(s)
            return s
        }
        let robin = UserDefaults.standard.string(forKey: "birdbrain.debugEvidenceBird") == "robin"
        let (sci, name) = robin ? ("Turdus migratorius", "American Robin") : ("Buteo lineatus", "Red-shouldered Hawk")
        if !robin { _ = call("Cyanocitta cristata", "Blue Jay", 200, hits: 2, 0.9) }
        for ago in [160.0, 90] { _ = call(sci, name, ago, hits: 2, 0.84) }
        let last = call(sci, name, 20, hits: 2, 0.91)
        try? store.context.save()
        return (store, last)
    }
}
#endif
