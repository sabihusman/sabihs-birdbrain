#if DEBUG
import SwiftData
import SwiftUI

/// Debug builds only, `-birdbrain.debugNight YES`: the night page over a made-up night kept in memory, so it can be looked
/// at on a phone without touching its birds (`-birdbrain.debugNightEnd YES`: the lower half of the page). The clips have no files, so "Play the night" says so.
struct NightDemo: View {
    static var wanted: Bool { UserDefaults.standard.bool(forKey: "birdbrain.debugNight") }
    @State private var made = NightDemo.make()

    private var end: Bool { UserDefaults.standard.bool(forKey: "birdbrain.debugNightEnd") }

    var body: some View {
        NavigationStack {
            NightPage(model: made.model)
                .frame(height: end ? 2150 : nil)
                .frame(maxHeight: .infinity, alignment: end ? .bottom : .top)
                .navigationDestination(for: Species.self) { SpeciesPage(species: $0) }
        }
        .modelContainer(made.store.context.container)
    }

    private static func make() -> (model: ListenModel, store: SightingStore) {
        let store = try! SightingStore.inMemory()
        let log = ListenLog(url: URL.temporaryDirectory.appending(path: "night-demo.json"))
        log.deleteAll()
        let night = Night(eveningOf: .now.addingTimeInterval(-86_400), latitude: 41.963, longitude: -87.634)
        let start = night.start.addingTimeInterval(5 * 3600)
        for minute in stride(from: 0.0, to: night.end.timeIntervalSince(start) / 60, by: 0.75) {
            let t = start.addingTimeInterval(minute * 60)
            log.heard(from: t, to: t.addingTimeInterval(3), session: "demo", night: true, latitude: 41.963, longitude: -87.634,
                      battery: 0.93 - minute / 2400, charging: false)
        }
        log.stopped(session: "demo", at: night.end)
        let sunrise = night.sunrise ?? night.end
        func call(_ scientific: String, _ common: String, _ time: Date, seconds: Double, _ confidence: Double) {
            let d = DetectionRecord(time: time, scientific: scientific, common: common, confidence: confidence, position: nil,
                                    recordingId: UUID().uuidString, offsetSec: 0, sessionId: "demo", model: "v3.0")
            let s = SightingRecord(from: d)
            s.lastTime = time.addingTimeInterval(seconds)
            s.hits = max(1, Int(seconds / 3))
            store.context.insert(d)
            store.context.insert(s)
        }
        for m in [40.0, 95, 180, 188, 310] { call("Strix varia", "Barred Owl", start.addingTimeInterval(m * 60), seconds: 60, 0.93) }
        for m in [120.0, 131] { call("Bubo virginianus", "Great Horned Owl", start.addingTimeInterval(m * 60), seconds: 40, 0.88) }
        call("Anser caerulescens", "Snow Goose", start.addingTimeInterval(200 * 60), seconds: 0, 0.66)
        for m in [-38.0, -30, -12, 8] { call("Cardinalis cardinalis", "Northern Cardinal", sunrise.addingTimeInterval(m * 60), seconds: 90, 0.96) }
        for m in [-15.0, 5, 30] { call("Poecile atricapillus", "Black-capped Chickadee", sunrise.addingTimeInterval(m * 60), seconds: 45, 0.9) }
        try? store.context.save()
        return (ListenModel(store: store, log: log), store)
    }
}
#endif
