import SwiftData
import SwiftUI

/// "Ask" on a bird's picture (DECISIONS.md #175): a translucent button on the result card's photo opens this sheet,
/// a chat about that bird for members (`/v1/ask`, answers
/// from Wikipedia, NatureServe and, when it is on, eBird). Each question is answered on its own: the server does not remember the
/// earlier ones, and the sheet says so. Earlier questions about the bird are shown again from this phone (#248).
struct AskSheet: View {
    let species: Species
    var account: Account = .shared
    /// Opened from a recording the bird was heard in, so it counts as found.
    var found = false
    var history: AskHistory = .shared
    /// Questions left today, asked of the server when the sheet opens; nil until it is known.
    @State private var left: Int?
    @State private var signingIn = false
    @State private var question = ""
    @State private var turns: [Turn] = []
    @State private var busy = false
    @FocusState private var typing: Bool
    /// What comes before the questions (#229): the bird has to be found, then the yes to the AI company.
    enum Gate: Equatable { case checking, notFound, consent([String]?), open }
    @State private var gate = Gate.checking
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @AppStorage(EbirdSwitch.key) private var ebird = false

    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        var answer: API.Answer?
        var error: String?
        /// When it was asked, for one from before.
        var askedAt: Date?
    }

    private static let maxQuestion = 500

    /// Debug builds only: `-birdbrain.debugAskDemo YES` answers with a fixed sample on the phone, so the sheet can be
    /// seen in the simulator without an account; nothing is sent.
    private var demo: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "birdbrain.debugAskDemo")
        #else
        false
        #endif
    }

    private var canAsk: Bool { demo || account.isApproved }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(palette.line)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Metrics.s3) {
                        if !canAsk {
                            locked
                        } else {
                            switch gate {
                            case .checking: ProgressView()
                            case .notFound: Text(AskRules.notFoundText(species.common)).foregroundStyle(palette.text)
                            case .consent(let services):
                                AskConsentCard(services: services, allow: {
                                    if let id = account.user?.id, let services { AskRules.give(id, services: services) }
                                    gate = .open
                                }, refuse: { dismiss() })
                            case .open: if turns.isEmpty { intro }
                            }
                        }
                        ForEach(turns) { turn in
                            bubble(turn).id(turn.id)
                        }
                        if busy {
                            HStack(spacing: 8) { ProgressView(); Text("Thinking…").foregroundStyle(palette.muted) }
                                .id("thinking")
                        }
                    }
                    .padding(Metrics.s3)
                }
                .onChange(of: turns.count) { old, _ in
                    if old == 0 { proxy.scrollTo(turns.last?.id, anchor: .top) } else { withAnimation { proxy.scrollTo(turns.last?.id, anchor: .top) } }
                }
            }
            if canAsk && gate == .open { composer }
        }
        .background(palette.page)
        .task(id: account.user?.id) { await check() }
        .onChange(of: gate) { if gate == .open { opened() } }
        .sheet(isPresented: $signingIn) { SignInSheet(account: account) }
    }

    private func check() async {
        guard !demo else { gate = .open; return }
        #if DEBUG
        if ShotDemo.wanted { gate = .open; return } // a picture: no yes is stored
        #endif
        guard canAsk, let user = account.user, gate == .checking else { return }
        guard user.role == "admin" || found || AskRules.hasFound(species, friends: .shared, context: context) else { gate = .notFound; return }
        let services = await AskRules.services()
        gate = AskRules.needsConsent(user.id, services: services) ? .consent(services) : .open
    }

    /// The questions from before come back, and the count is the server's, not the daily rule (#248).
    private func opened() {
        guard !demo, let user = account.user else { return }
        history.open(user.id)
        if turns.isEmpty { turns = history.about(species).map { Turn(question: $0.question, answer: $0.answer, askedAt: $0.askedAt) } }
        left = history.leftToday()
        Task { if let now = await account.questionsLeft() { left = now } }
    }

    private var header: some View {
        HStack(spacing: Metrics.s2) {
            BirdPicture(species: species).frame(width: 44, height: 44).clipShape(Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text("Ask about the \(species.common)").font(.headline).foregroundStyle(palette.text)
                    .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
                Text(species.scientific).font(.caption).italic().foregroundStyle(palette.muted)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .foregroundStyle(palette.muted)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, Metrics.s3)
        .padding(.top, Metrics.s3)
        .padding(.bottom, Metrics.s2)
    }

    /// Before the first question: what it does, and a few questions to tap.
    private var intro: some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            if demo {
                Label("Mock-up: sample answers on this phone, nothing is sent.", systemImage: "hammer")
                    .font(.caption.weight(.semibold)).foregroundStyle(palette.warn)
            }
            Text("Ask anything about this bird. Answers come from \(EbirdSwitch.sources(ebird)), and name their sources.")
                .font(.subheadline).foregroundStyle(palette.muted)
            ForEach(suggestions, id: \.self) { s in
                Button { ask(s) } label: {
                    Text(s).font(.subheadline).foregroundStyle(palette.text)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(palette.card))
                        .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).stroke(palette.line))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var suggestions: [String] { Self.suggestions(ebird: ebird) }

    /// The questions to tap before the first one: they show what kind of thing to ask (Sabih liked them, Dec 20).
    /// "Near me" needs eBird; without it, NatureServe's question (#237).
    static func suggestions(ebird: Bool) -> [String] {
        ["What does its song sound like?", ebird ? "Is it common near me this time of year?" : "Is it an endangered bird?",
         "How do I tell it apart from similar birds?", "What does it eat?"]
    }

    private var locked: some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            Text(account.user == nil
                 ? "With a free account you can ask about the birds you’ve found."
                 : account.user?.status == "pending" ? "Questions unlock once Sabih approves your account."
                                                     : "Your account cannot use member features.")
                .foregroundStyle(palette.text)
            if account.user == nil { Button("Sign in or create an account") { signingIn = true }.buttonStyle(PrimaryButtonStyle()) }
        }
        .card()
    }

    private func bubble(_ turn: Turn) -> some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            if let when = turn.askedAt {
                Text(when.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(palette.muted)
                    .frame(maxWidth: .infinity)
            }
            HStack {
                Spacer(minLength: 48)
                Text(turn.question)
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 18).fill(palette.accent))
            }
            if let a = turn.answer {
                VStack(alignment: .leading, spacing: 8) {
                    Text(a.answer).foregroundStyle(palette.text)
                    AnswerSources(answer: a)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.line))
                .padding(.trailing, 32)
            } else if let e = turn.error {
                Text(e).font(.subheadline).foregroundStyle(palette.error)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if account.user?.role != "admin" {
                Text(AskRules.leftText(left) ?? AskRules.limitText).font(.footnote.weight(.semibold)).foregroundStyle(palette.text)
            }
            HStack(alignment: .bottom, spacing: Metrics.s2) {
                TextField("Ask about the \(species.common)", text: $question, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 22).fill(palette.card))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(palette.line))
                    .onChange(of: question) { if question.count > Self.maxQuestion { question = String(question.prefix(Self.maxQuestion)) } }
                    .submitLabel(.send)
                    .onSubmit { ask(question) }
                Button { ask(question) } label: {
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(palette.onAccent)
                        .frame(width: 44, height: 44).background(Circle().fill(palette.accent))
                }
                .disabled(!canSend)
                .opacity(canSend ? 1 : 0.4)
                .accessibilityLabel("Ask")
            }
            Text("AI answers can be wrong; check the sources. Each question is answered on its own. "
                 + AskRules.sentNote(question: question, position: position, nearby: ebird))
                .font(.caption2).foregroundStyle(palette.muted)
        }
        .padding(Metrics.s3)
        .background(palette.surface2.ignoresSafeArea())
    }

    private var position: (Double, Double)? {
        LocationService.shared.location.map { ($0.coordinate.latitude, $0.coordinate.longitude) }
    }

    private var canSend: Bool { !busy && left != 0 && question.trimmingCharacters(in: .whitespaces).count >= 3 }

    private func ask(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3, !busy, left != 0 else { return }
        question = ""
        turns.append(Turn(question: q))
        let i = turns.count - 1
        busy = true
        Task {
            defer { busy = false }
            if demo {
                try? await Task.sleep(for: .seconds(1.2))
                turns[i].answer = Self.sample(for: species, question: q)
                return
            }
            do {
                let answer = try await AskRules.send(AskRegion.shape(species: species.scientific, question: q,
                                                                     latitude: position?.0, longitude: position?.1, nearby: ebird),
                                                     account: account, friends: .shared, context: context)
                turns[i].answer = answer
                if let now = answer.left { left = now }
                history.add(species, question: q, answer: answer)
            } catch {
                turns[i].error = error.localizedDescription
                if (error as? API.Failure)?.code == "user_cap" { left = 0 }
            }
        }
    }

    /// The mock-up's fixed answer (debug builds only).
    static func sample(for species: Species, question: String) -> API.Answer {
        let wiki = "https://en.wikipedia.org/wiki/\(species.common.replacingOccurrences(of: " ", with: "_"))"
        return API.Answer(
            answer: "Sample answer for the mock-up: the real one comes from the server's AI and names a source for each "
                + "fact, for example the \(species.common)'s song from Wikipedia's Description section, how common it is from "
                + "eBird's last 30 days, and its conservation status from NatureServe.",
            source: .init(title: "Wikipedia", url: wiki), citations: nil, context: "sections",
            sources: [.init(name: "Wikipedia", url: wiki), .init(name: "eBird", url: "https://ebird.org"),
                      .init(name: "NatureServe", url: "https://explorer.natureserve.org")])
    }
}

/// The translucent "Ask" on a bird's picture.
struct AskPill: View {
    var title = "Ask", icon = "bubble.left.and.text.bubble.right", spoken = "Ask about this bird"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
                .background(Color.black.opacity(0.25), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.35)))
                .environment(\.colorScheme, .dark)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
    }
}
