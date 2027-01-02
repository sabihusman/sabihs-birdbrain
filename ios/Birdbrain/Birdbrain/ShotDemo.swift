#if DEBUG
import SwiftData
import SwiftUI

/// Debug builds only: the App Store's pictures (DECISIONS.md #234). `-birdbrain.debugShot listen` (or sightings, map,
/// bird, calendar, evidence, night, flyway) opens one screen over made-up birds in Chicago, kept in memory. The phone's
/// own birds, place and sign-in are neither read nor changed, the microphone stays off, and the clock is hidden.
enum ShotDemo {
    nonisolated static let scene = UserDefaults.standard.string(forKey: "birdbrain.debugShot")
    nonisolated static var wanted: Bool { scene != nil }
    static let place = LocationService.PickedPlace(name: "Chicago, IL", latitude: 41.963, longitude: -87.634)

    static var tab: AppTab? {
        switch scene {
        case "sightings": .sightings
        case "map": .map
        case "settings", "settings-out": .settings
        default: nil
        }
    }

    /// Birds of a Chicago winter, with where along the lakefront and how long ago each called.
    private static let calls: [(sci: String, name: String, minutes: Double, hits: Int, confidence: Double, north: Double, east: Double)] = [
        ("Cardinalis cardinalis", "Northern Cardinal", 0.3, 9, 0.97, 0.0, -0.004),
        ("Poecile atricapillus", "Black-capped Chickadee", 1.5, 6, 0.94, 0.0035, -0.011),
        ("Cyanocitta cristata", "Blue Jay", 4, 4, 0.91, 0.0085, -0.015),
        ("Dryobates pubescens", "Downy Woodpecker", 7, 3, 0.86, -0.005, -0.0135),
        ("Sitta carolinensis", "White-breasted Nuthatch", 9, 3, 0.83, 0.0125, -0.019),
        ("Spinus tristis", "American Goldfinch", 12, 2, 0.79, -0.0105, -0.0095),
        ("Bubo virginianus", "Great Horned Owl", 26 * 60, 5, 0.92, -0.016, -0.006),
        ("Junco hyemalis", "Dark-eyed Junco", 27 * 60, 4, 0.88, -0.0215, -0.0045),
        ("Melanerpes carolinus", "Red-bellied Woodpecker", 28 * 60, 3, 0.85, 0.001, -0.023),
        ("Corvus brachyrhynchos", "American Crow", 29 * 60, 7, 0.95, -0.0085, -0.026),
        ("Branta canadensis", "Canada Goose", 50 * 60, 8, 0.96, -0.027, -0.003),
        ("Larus delawarensis", "Ring-billed Gull", 51 * 60, 5, 0.9, 0.003, -0.0035),
        ("Cardinalis cardinalis", "Northern Cardinal", 52 * 60, 4, 0.93, -0.019, -0.018),
    ]

    static let container: ModelContainer = {
        let context = try! SightingStore.inMemory().context, now = Date.now
        for c in calls where scene != "quiet" || c.minutes > 24 * 60 { // "quiet": the tree before anything is heard today (#239)
            let time = now.addingTimeInterval(-c.minutes * 60)
            let d = DetectionRecord(time: time, scientific: c.sci, common: c.name, confidence: c.confidence,
                                    position: Position(latitude: place.latitude + c.north, longitude: place.longitude + c.east, accuracy: 40, fixTime: time),
                                    recordingId: nil, offsetSec: nil, sessionId: "shot", model: "v3.0")
            let s = SightingRecord(from: d)
            s.hits = c.hits
            context.insert(d)
            context.insert(s)
        }
        try? context.save()
        return context.container
    }()

    static var heard: [ListenModel.HeardBird] {
        calls.filter { $0.minutes < 60 }.enumerated().map { i, c in
            ListenModel.HeardBird(species: Species(index: -1 - i, scientific: c.sci, common: c.name, isBird: true), best: Float(c.confidence),
                                  windows: c.hits, lastHeard: .now.addingTimeInterval(-c.minutes * 60))
        }
    }

    private static let cardinal = Species(index: -1, scientific: "Cardinalis cardinalis", common: "Northern Cardinal", isBird: true)

    /// A made-up member for the signed-in pages (#248); everywhere else the pictures are signed out.
    static var user: API.User? {
        ["settings", "account", "ask", "done", "questions"].contains(scene)
            ? .init(id: "shot", email: "robin@example.com", name: "Robin Field", status: "approved", role: "member") : nil
    }

    /// Two questions from this morning, in a folder of their own.
    static let questions: AskHistory = {
        let h = AskHistory(folder: .temporaryDirectory.appending(path: "shot-\(UUID())"))
        h.open("shot")
        let wiki = "https://en.wikipedia.org/wiki/Northern_cardinal"
        func answer(_ text: String, left: Int) -> API.Answer {
            .init(answer: text, source: .init(title: "Wikipedia", url: wiki), citations: nil, context: "sections", sources: [.init(name: "Wikipedia", url: wiki)], left: left)
        }
        h.add(cardinal, question: "What does it eat?", answer: answer("Mostly seeds, with grain and fruit. It also eats insects, and feeds its young almost only insects.", left: 2), now: .now.addingTimeInterval(-900))
        h.add(cardinal, question: "Do females sing too?", answer: answer("Yes. Both sing, which is unusual among North American songbirds. The song is a run of clear whistles.", left: 1), now: .now.addingTimeInterval(-600))
        return h
    }()

    /// The screens that are not a tab.
    @ViewBuilder static var page: some View {
        switch scene {
        case "bird":
            NavigationStack { SpeciesPage(species: Species(index: -1, scientific: "Cardinalis cardinalis", common: "Northern Cardinal", isBird: true)) }
                .modelContainer(container)
        case "calendar": NavigationStack { SeasonPage() }.modelContainer(container)
        case "evidence": EvidenceDemo()
        case "night": NightDemo()
        case "flyway": FlywayDemo()
        case "signin": SignInSheet(account: .shared)
        case "signup": SignInSheet(account: .shared, mode: .create, step: .email)
        case "code": SignInSheet(account: .shared, step: .code(.init(challenge: "", expiresInSeconds: 600, email: "robin@example.com")))
        case "done": SignInSheet(account: .shared, mode: .create, step: .done)
        case "ask": AskSheet(species: cardinal, history: questions).modelContainer(container)
        case "account": SettingsView(opensOn: .account).modelContainer(container)
        case "identification": SettingsView(opensOn: .identification).modelContainer(container)
        case "layout": SettingsView(opensOn: .layout).modelContainer(container)
        case "data": SettingsView(opensOn: .data).modelContainer(container)
        case "trial-new": TrialSheet(pass: .demo(.new), account: .shared)
        case "trial-days": TrialSheet(pass: .demo(.trial(daysLeft: 5)), account: .shared)
        case "trial-ended": TrialSheet(pass: .demo(.ended), account: .shared)
        case "questions": NavigationStack { PastQuestionsPage(history: questions) }
        default: EmptyView()
        }
    }

    static var isPage: Bool { ["bird", "calendar", "evidence", "night", "flyway", "signin", "signup", "code", "done", "ask", "account", "identification", "layout",
                                 "data", "questions", "trial-new", "trial-days", "trial-ended"].contains(scene) }
}
#endif
