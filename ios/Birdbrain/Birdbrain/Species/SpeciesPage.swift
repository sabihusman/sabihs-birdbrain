import SwiftData
import SwiftUI

/// A bird's page (DECISIONS.md #154): its names and colour, your sightings of it, and "About this bird" from
/// Wikipedia (summary, picture with its credit, and the Description / Song and calls / Habitat / Diet excerpts), as the
/// web app's species page and `about-bird.ts` show them.
struct SpeciesPage: View {
    let species: Species
    /// Opened from Listen's "Not usual here" list: the page says so (#180).
    var notUsual = false
    /// Opened from the ✓ in the Species list: the page goes to the Species ID card (#207).
    var toCard = false
    /// Once the reader scrolls, the page never moves by itself again.
    @State private var settled = false
    @Query private var sightings: [SightingRecord]
    @State private var reload = 0
    /// The Wikipedia sections, for the "Not usual here" card's range paragraph.
    @State private var sections: WikiClient.SectionsResult?
    /// "Ask" on the bird's picture opens the chat sheet, as on Listen's cards (#203).
    @State private var asking: Species?
    /// "How sure is it?" on the picture (#226).
    @State private var proving: SightingRecord?

    init(species: Species, notUsual: Bool = false, toCard: Bool = false) {
        self.species = species
        self.notUsual = notUsual
        self.toCard = toCard
        let scientific = species.scientific
        _sightings = Query(filter: #Predicate<SightingRecord> { $0.scientific == scientific },
                           sort: \SightingRecord.lastTime, order: .reverse)
    }

    var body: some View {
        ScrollViewReader { proxy in
            page
                .onScrollPhaseChange { _, phase in if phase == .interacting { settled = true } }
                .task { showCard(proxy) }
                // Wikipedia's text arrives above the card and pushes it down: go back to it.
                .onChange(of: sections == nil) { showCard(proxy) }
        }
    }

    private func showCard(_ proxy: ScrollViewProxy) {
        guard toCard, !settled else { return }
        Task { // after the new rows are laid out
            try? await Task.sleep(for: .milliseconds(50))
            if !settled { proxy.scrollTo(SpeciesIDCard.scrollID, anchor: .top) }
        }
    }

    private var page: some View {
        List {
            Group {
            // About this bird first, with "Ask" on its picture (Sabih, #203); the sightings and the members' card
            // follow the summary, and the Wikipedia sections come last.
            AboutBird(species: species, reload: reload, sections: $sections, onAsk: { asking = species },
                      onProof: species.isBird ? sightings.first.map { last in { proving = last } } : nil) {
            Section {
                HStack(spacing: 12) {
                    Circle().fill(species.color.color).frame(width: 18, height: 18)
                    VStack(alignment: .leading) {
                        Text(species.common).font(.title2.bold())
                        Text(species.scientific).italic().foregroundStyle(.secondary)
                    }
                }
                if let rows = FriendsModel.shared.spotted[species.scientific], !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(BirdList.describe(rows)).font(.subheadline)
                        Text(rows.prefix(3).map { "\($0.name): \(BirdList.fmtDay($0.lastSeen))" }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let last = sightings.first {
                    LabeledContent("Your sightings", value: "\(sightings.count)")
                    LabeledContent("Last heard", value: last.lastTime.formatted(date: .abbreviated, time: .shortened))
                    if species.isBird { NavigationLink("How sure is it?") { EvidencePage(sighting: last) } }
                } else {
                    Text("Not in your sightings yet.").foregroundStyle(.secondary)
                }
                if species.isBird { NavigationLink("Migration map") { FlywayPage(bird: BirdNames.v3(species)) } }
                RemoveBirdButton(species: species, hasSightings: !sightings.isEmpty)
            }
            if notUsual { NotUsualCard(sections: sections) }
            // Members' card: the latest place, the bird's clip and "Sighting history" (#181, #187).
            SpeciesIDCard(species: species)
            }
            }
            .cardRows()
        }
        .themedList()
        .navigationDestination(item: $proving) { EvidencePage(sighting: $0) }
        .sheet(item: $asking) { bird in
            AskSheet(species: bird)
                .onAppear { Flip.shared.holdUpright(true) }
                .onDisappear { Flip.shared.holdUpright(false) }
        }
        .navigationTitle(species.common)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { reload += 1 }
    }
}
