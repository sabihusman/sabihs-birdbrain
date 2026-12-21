import SwiftData
import SwiftUI

/// A bird's page (DECISIONS.md #154): its names and colour, your sightings of it, and "About this bird" from
/// Wikipedia (summary, picture with its credit, and the Description / Song and calls / Habitat / Diet excerpts), as the
/// web app's species page and `about-bird.ts` show them.
struct SpeciesPage: View {
    let species: Species
    /// Opened from Listen's "Not usual here" list: the page says so (#180).
    var notUsual = false
    @Query private var sightings: [SightingRecord]
    @State private var summary: WikiClient.SummaryResult?
    @State private var sections: WikiClient.SectionsResult?
    private let wiki = WikiClient()
    @State private var signingIn = false

    init(species: Species, notUsual: Bool = false) {
        self.species = species
        self.notUsual = notUsual
        let scientific = species.scientific
        _sightings = Query(filter: #Predicate<SightingRecord> { $0.scientific == scientific },
                           sort: \SightingRecord.lastTime, order: .reverse)
    }

    var body: some View {
        List {
            Group {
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
                    // Members' list and map of every sighting (#181); others see why it is locked.
                    NavigationLink { SpeciesHistoryView(species: species) } label: { Text("Sighting history") }
                } else {
                    Text("Not in your sightings yet.").foregroundStyle(.secondary)
                }
                RemoveBirdButton(species: species, hasSightings: !sightings.isEmpty)
            }
            if notUsual { NotUsualCard(sections: sections) }
            Section("About this bird") { summaryView }
            AskBox(species: species, account: .shared, signingIn: $signingIn)
            sectionsView
            }
            .cardRows()
        }
        .themedList()
        .sheet(isPresented: $signingIn) { SignInSheet(account: .shared) }
        .navigationTitle(species.common)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            async let s = wiki.summary(for: species)
            async let t = wiki.sections(for: species)
            (summary, sections) = await (s, t)
        }
        .refreshable {
            async let s = wiki.summary(for: species, force: true)
            async let t = wiki.sections(for: species, force: true)
            (summary, sections) = await (s, t)
        }
    }

    @ViewBuilder private var summaryView: some View {
        switch summary {
        case nil:
            HStack { ProgressView(); Text("Loading Wikipedia summary…").foregroundStyle(.secondary) }
        case .ok(let s)?:
            VStack(alignment: .leading, spacing: 10) {
                if let thumb = s.thumbnail, let url = URL(string: thumb.source) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                    } placeholder: {
                        Color.secondary.opacity(0.1).frame(height: 180)
                    }
                    .accessibilityLabel("\(s.title) (Wikipedia image)")
                    if let credit = s.image { imageCredit(credit) }
                }
                if let d = s.description { Text(d).font(.subheadline).foregroundStyle(.secondary) }
                Text(s.extract)
                if let url = URL(string: s.pageURL) {
                    Link("Read the full Wikipedia article", destination: url)
                }
                Text("Looked up by \(s.lookedUpBy) name · text CC BY-SA 4.0 · saved \(s.fetchedAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        case .disambiguation(let page, let search)?:
            Text("Wikipedia has several pages with this name.")
            if let p = URL(string: page) { Link("Open the disambiguation page", destination: p) }
            if let s = URL(string: search) { Link("Search Wikipedia", destination: s) }
        case .notFound(let search)?:
            Text("No Wikipedia page found.")
            if let s = URL(string: search) { Link("Search Wikipedia", destination: s) }
        case .offline?:
            Text("Offline, and this page isn’t saved yet. Pull down to try again.")
        case .error(let message)?:
            Text("Wikipedia request failed: \(message). Pull down to try again.")
        }
    }

    private func imageCredit(_ c: WikiClient.ImageCredit) -> some View {
        HStack(spacing: 4) {
            Text("Image: \(c.artist.map { "\($0), " } ?? "")")
            if let license = c.license {
                if let u = c.licenseURL.flatMap(URL.init(string:)) { Link(license, destination: u) } else { Text(license) }
            } else {
                Text("see licence on Commons")
            }
            if let u = URL(string: c.filePageURL) { Text("·"); Link("image file page", destination: u) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var sectionsView: some View {
        switch sections {
        case nil:
            Section { Text("Loading article sections…").font(.footnote).foregroundStyle(.secondary) }
        case .ok(let s)?:
            if s.sections.isEmpty {
                Section { Text("No Description, Song, Habitat or Diet section on Wikipedia.").font(.footnote).foregroundStyle(.secondary) }
            } else {
                Section {
                    ForEach(s.sections, id: \.kind) { section in
                        DisclosureGroup(section.kind.label) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(section.text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, p in
                                    Text(p)
                                }
                                if let u = URL(string: section.url) {
                                    Link(section.truncated ? "Full “\(section.heading)” section on Wikipedia"
                                                           : "“\(section.heading)” on Wikipedia", destination: u)
                                        .font(.footnote)
                                }
                            }
                        }
                    }
                }
            }
        case .notFound?, .offline?, .error?:
            EmptyView()
        }
    }
}
