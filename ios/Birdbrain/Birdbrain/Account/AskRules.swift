import SwiftData
import SwiftUI

/// What the Ask sheet and the Ask box share (DECISIONS.md #229), as the web app's `ask-common.ts` and `ask-consent.ts`:
/// the permission before a question goes to an AI company (Apple's guideline 5.1.2(i)), and the member rules: three
/// questions a day, about birds on your own list. The server decides both rules; the words here only spare someone
/// typing a question it would refuse.
nonisolated enum AskRules {
    static let perDay = 3 // ASK_DAILY_PER_USER on the server
    static let limitText = "You can ask \(perDay) questions a day, about birds you’ve found."

    static func notFoundText(_ common: String) -> String {
        "You can ask about birds you’ve found. Once Birdbrain hears a \(common) for you, you can ask about it here."
    }

    /// Above the question box. Nothing from an older server, or while plenty are left (the admin).
    static func leftText(_ left: Int?) -> String? {
        guard let left, left <= perDay else { return nil }
        return left == 0 ? "No questions left today. Come back tomorrow." : "\(left) question\(left == 1 ? "" : "s") left today."
    }

    /// Exactly what goes to the server with this question.
    static func sentNote(question: String, position: (Double, Double)?, nearby ebird: Bool = true) -> String {
        let region = position.map { AskRegion.region(latitude: $0.0, longitude: $0.1) } ?? "none"
        let nearby = position != nil && AskRegion.isNearbyQuestion(question)
        return "Sends: species, question, region \(AskRegion.describe(region))\(position == nil ? " (location off)" : "")"
            + (!ebird ? ". Nothing else." : nearby ? " and your position to ~10 km. Nothing else." : ". “Near me” questions add your position (~10 km) when location is on.")
    }

    // MARK: Permission, per account on this phone, with the companies it was given for

    /// v2: the yes also says the person is 18 or over (#246), so everyone is asked once more. Only the yes is kept, no age.
    private static func key(_ userId: String) -> String { "birdbrain.ask-consent.v2:\(userId)" }

    static func consent(_ userId: String, defaults: UserDefaults = .standard) -> [String]? {
        let list = defaults.stringArray(forKey: key(userId)) ?? []
        return list.isEmpty ? nil : list
    }

    /// Whether to ask before sending: no yes yet, or a company it did not name. `services`: nil when unknown.
    static func needsConsent(_ userId: String, services: [String]?, defaults: UserDefaults = .standard) -> Bool {
        guard let given = consent(userId, defaults: defaults) else { return true }
        return (services ?? []).contains { !given.contains($0) }
    }

    static func give(_ userId: String, services: [String], defaults: UserDefaults = .standard) { defaults.set(services, forKey: key(userId)) }
    static func withdraw(_ userId: String, defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key(userId)) }

    /// The yes and the age in one tap.
    static let allow = "I’m 18 or over. Allow"

    static func consentLines(_ services: [String]?) -> [String] {
        ["Your question is answered by an AI company: \(Help.aiServices(services)).",
         "They get the bird’s name, your question and what Birdbrain looked up about the bird, which can show your state or province.",
         "They don’t get your name, email, recordings or exact position.",
         "Asking is for people 18 and over."]
    }

    /// The companies by name from the server's public list (`GET /v1/ai-services`, #90), kept for offline.
    static func services() async -> [String]? {
        struct Answer: Decodable { let services: [String]; let ebird: Bool? }
        let answer: Answer? = try? await API.call("/v1/ai-services", token: nil)
        if let answer { EbirdSwitch.store(answer.ebird) }
        if let a = answer, !a.services.isEmpty {
            UserDefaults.standard.set(a.services.joined(separator: "\n"), forKey: Help.aiServicesKey)
            return a.services
        }
        let stored = UserDefaults.standard.string(forKey: Help.aiServicesKey) ?? ""
        return stored.isEmpty ? nil : stored.split(separator: "\n").map(String.init)
    }

    /// Whether this bird is on the account's list, or among this phone's sightings and about to be.
    @MainActor static func hasFound(_ species: Species, friends: FriendsModel, context: ModelContext) -> Bool {
        let name = BirdNames.v3(species).scientific
        if friends.birdList?.species.contains(where: { BirdNames.v3(scientific: $0.sci) == name }) == true { return true }
        return ((try? context.fetchCount(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.scientific == name }))) ?? 0) > 0
    }

    /// Sends the question. A bird found a moment ago may not be on the account's list yet: send the list, then try once more.
    @MainActor static func send(_ request: AskRegion.Request, account: Account, friends: FriendsModel, context: ModelContext) async throws -> API.Answer {
        do {
            return try await account.ask(request)
        } catch let f as API.Failure where f.code == "not_your_bird" {
            await friends.sync(context: context)
            return try await account.ask(request)
        }
    }
}

/// Whether the server uses eBird for this app (DECISIONS.md #237). Off until the Cornell Lab allows it in a paid app, and
/// off whenever the server has not said otherwise. Turning it on needs no new version of the app.
nonisolated enum EbirdSwitch {
    static let key = "birdbrain.ebird.v1"
    private static let checkedKey = "birdbrain.ebird.checked.v1"

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    static func store(_ on: Bool?, defaults: UserDefaults = .standard, now: Date = .now) {
        defaults.set(on ?? false, forKey: key)
        defaults.set(now, forKey: checkedKey)
    }

    static func isDue(_ defaults: UserDefaults = .standard, now: Date = .now) -> Bool {
        guard let last = defaults.object(forKey: checkedKey) as? Date else { return true }
        return abs(now.timeIntervalSince(last)) > 86_400
    }

    /// Where the facts in an answer come from.
    static func sources(_ on: Bool) -> String { on ? "Wikipedia, NatureServe and eBird" : "Wikipedia and NatureServe" }
}

extension BirdNames {
    static func v3(scientific: String) -> String { shared?.v24ToV3[scientific] ?? scientific }
}

/// The permission card: what is sent, to whom, and what is not. Nothing goes before "Allow".
struct AskConsentCard: View {
    let services: [String]?
    let allow: () -> Void
    let refuse: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            Text("Before you ask").font(.headline)
            if let services {
                ForEach(AskRules.consentLines(services), id: \.self) { Text($0).font(.subheadline) }
                Text("You can change this in Settings › Account.").font(.footnote).foregroundStyle(palette.muted)
                Link("Privacy policy", destination: PublicPages.privacy).font(.footnote)
                Button(action: allow) { Text(AskRules.allow).frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.borderedProminent)
                Button(action: refuse) { Text("Not now").frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.bordered)
            } else {
                Text("Couldn’t check which AI company answers questions. Check your connection and try again.").foregroundStyle(palette.error)
            }
        }
        .foregroundStyle(palette.text)
    }
}

/// Settings › Account, for members: the same permission as a switch, off until someone says yes. Turning it on shows the
/// same card first; turning it off takes the yes back at once.
struct AskConsentToggle: View {
    let userId: String
    @State private var on = false
    @State private var asking = false
    @State private var checked = false
    @State private var services: [String]?
    @Environment(\.palette) private var palette

    var body: some View {
        Toggle("Answer my questions with AI", isOn: Binding(get: { on }, set: set))
            .onAppear { on = AskRules.consent(userId) != nil }
            // Closed without a yes: off again.
            .sheet(isPresented: $asking, onDismiss: { on = AskRules.consent(userId) != nil }) {
                ScrollView {
                    if checked {
                        AskConsentCard(services: services) {
                            AskRules.give(userId, services: services ?? [])
                            asking = false
                        } refuse: { asking = false }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .contentMargins(Metrics.s4, for: .scrollContent)
                .background(palette.card)
                .presentationDetents([.medium, .large])
                .task {
                    services = await AskRules.services()
                    checked = true
                }
            }
    }

    private func set(_ next: Bool) {
        on = next
        guard next else { return AskRules.withdraw(userId) }
        checked = false
        asking = true
    }
}
