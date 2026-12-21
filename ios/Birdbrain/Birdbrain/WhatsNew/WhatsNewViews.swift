import SwiftUI

/// The one-line strip on Listen (the web app's design B): the app's mark, the words, "See ›", and × to close. It
/// already counts as seen when it appears.
struct WhatsNewStrip: View {
    let text: String
    let onSee: () -> Void
    let onClose: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            Image("Logo").resizable().scaledToFit().frame(width: 24, height: 24).clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            Text(text).font(.subheadline).foregroundStyle(palette.text).lineLimit(2)
            Spacer(minLength: 4)
            Button("See ›", action: onSee).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(palette.muted).frame(width: 32, height: 32)
            }
            .accessibilityLabel("Close")
        }
        .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).stroke(palette.line))
        .accessibilityElement(children: .contain)
    }
}

/// What a card's last buttons do.
enum WhatsNewAction { case signUp, signIn, mute }

/// The swipe cards (design C): one per page, "Next ›", and on the last card the audience's buttons; "Don't show me
/// this again" turns all later pop-ups off.
struct WhatsNewCards: View {
    let entry: WhatsNew.Entry
    let audience: WhatsNew.Audience
    let onAction: (WhatsNewAction) -> Void
    @State private var index = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    private var cards: [WhatsNew.Card] { entry.cards[audience] ?? [] }

    var body: some View {
        VStack(spacing: Metrics.s3) {
            HStack {
                Text(cards.count > 1 ? "\(index + 1) of \(cards.count)" : "").font(.footnote).foregroundStyle(palette.muted)
                Spacer()
                Button("Close ×") { dismiss() }.font(.subheadline.weight(.semibold))
            }
            TabView(selection: $index) {
                ForEach(Array(cards.enumerated()), id: \.offset) { i, card in
                    cardView(card).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: cards.count > 1 ? .always : .never))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            if index < cards.count - 1 {
                Button("Next ›") { withAnimation { index += 1 } }.buttonStyle(PrimaryButtonStyle())
            } else if audience == .signedOut {
                VStack(spacing: 8) {
                    Button("Create free account") { close(.signUp) }.buttonStyle(PrimaryButtonStyle())
                    Button("Sign in") { close(.signIn) }.font(.headline)
                    Text("Free, no ads. Sabih approves new accounts, so it can take a little while. Listening never needs an account.")
                        .font(.footnote).foregroundStyle(palette.muted).multilineTextAlignment(.center)
                }
            } else {
                Button("Got it") { dismiss() }.buttonStyle(PrimaryButtonStyle())
            }
            Button("Don’t show me this again") { close(.mute) }.font(.footnote).foregroundStyle(palette.muted)
        }
        .padding(Metrics.s3)
        .background(palette.page)
    }

    private func close(_ action: WhatsNewAction) {
        dismiss()
        onAction(action)
    }

    private func cardView(_ card: WhatsNew.Card) -> some View {
        VStack(alignment: .leading, spacing: Metrics.s3) {
            HStack(spacing: 6) {
                Image("Logo").renderingMode(.original).resizable().scaledToFit().frame(width: 16, height: 16)
                    .clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
                Text(entry.kind == .new ? "New this month" : "What’s new").font(.caption.weight(.semibold)).foregroundStyle(palette.muted)
            }
            Text(card.title).font(.title2.bold()).foregroundStyle(palette.text)
            Text(card.text).foregroundStyle(palette.text)
            Spacer(minLength: 0)
            Image(systemName: card.symbol)
                .font(.system(size: 64, weight: .regular))
                .foregroundStyle(palette.accent)
                .frame(maxWidth: .infinity, minHeight: 150)
                .background(RoundedRectangle(cornerRadius: Metrics.cardRadius).fill(palette.surface2))
                .accessibilityHidden(true)
            Spacer(minLength: 28)
        }
        .padding(Metrics.s3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius).fill(palette.card))
        .padding(.horizontal, 2)
    }
}

/// Settings › What's new: the switch for the pop-ups, then everything announced so far, grouped New, Fixed and Coming
/// up; one that is still running can open its cards again. Opening it clears the dot on the Settings row.
struct WhatsNewPage: View {
    @State private var service = WhatsNewService.shared
    @State private var showing: WhatsNew.Entry?
    @State private var signIn: SignInSheet.Mode?
    @Environment(\.palette) private var palette
    private let groups: [(WhatsNew.Kind, String)] = [(.new, "New"), (.fixed, "Fixed"), (.coming, "Coming up")]

    var body: some View {
        let now = Date.now
        let entries = WhatsNew.listed(now)
        let audience = WhatsNew.audience(status: Account.shared.user?.status)
        List {
            Group {
                Section {
                    Toggle("Show new features on Listen", isOn: Binding(get: { !service.state.muted }, set: { service.setMuted(!$0) }))
                } footer: {
                    Text("A one-line note, once per feature. Off: they only appear here.")
                }
                ForEach(groups, id: \.0) { kind, title in
                    let items = entries.filter { $0.kind == kind }
                    if !items.isEmpty {
                        Section(title) {
                            ForEach(items, id: \.id) { e in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(e.title).font(.headline).foregroundStyle(palette.text)
                                    Text(e.text).font(.subheadline).foregroundStyle(palette.text)
                                    if let audience, !(e.cards[audience] ?? []).isEmpty, WhatsNew.isRunning(e, now: now) {
                                        Button("See the cards ›") { showing = e }.font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("What’s new")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { service.markOpened() }
        .sheet(item: $showing) { e in
            if let audience {
                WhatsNewCards(entry: e, audience: audience) { action in
                    switch action {
                    case .mute: service.setMuted(true)
                    case .signUp: signIn = .create
                    case .signIn: signIn = .signIn
                    }
                }
            }
        }
        .sheet(item: $signIn) { mode in SignInSheet(account: .shared, mode: mode) }
    }
}

extension WhatsNew.Entry: Identifiable {}
