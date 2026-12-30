import SwiftUI

/// "About this bird": Wikipedia's summary (picture with its credit, and "Ask" on it when `onAsk` is set), then `middle`
/// (the species page's sightings and ID card, #203; a recording page's Ask box), then the
/// Description / Song and calls / Habitat / Diet excerpts, as the web app's `about-bird.ts`. Used by the species page
/// (#154) and a recording's page, for its top bird (#194).
struct AboutBird<Middle: View>: View {
    let species: Species
    /// Bumped by pull-to-refresh: fetch again, past the cache.
    var reload = 0
    /// The sections, shared with a page that needs them too (the "Not usual here" card).
    @Binding var sections: WikiClient.SectionsResult?
    /// The translucent "Ask" on the picture, as on Listen's cards (#175, #203); nil leaves the picture plain.
    var onAsk: (() -> Void)?
    /// "How sure is it?" beside it, for a bird heard before (#226).
    var onProof: (() -> Void)?
    @ViewBuilder var middle: Middle
    @State private var summary: WikiClient.SummaryResult?
    @State private var loaded: WikiClient.SectionsResult?
    /// The picture is open on the whole screen (#233).
    @State private var enlarged = false
    private let wiki = WikiClient()

    init(species: Species, reload: Int = 0, sections: Binding<WikiClient.SectionsResult?> = .constant(nil),
         onAsk: (() -> Void)? = nil, onProof: (() -> Void)? = nil, @ViewBuilder middle: () -> Middle) {
        self.species = species
        self.reload = reload
        _sections = sections
        self.onAsk = onAsk
        self.onProof = onProof
        self.middle = middle()
    }

    var body: some View {
        Group {
            Section("About this bird") { summaryView }
            middle
            sectionsView
        }
        .task(id: "\(species.scientific) \(reload)") {
            if reload == 0 { summary = nil; loaded = nil }
            async let s = wiki.summary(for: species, force: reload > 0)
            async let t = wiki.sections(for: species, force: reload > 0)
            (summary, loaded) = await (s, t)
            sections = loaded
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
                        image.resizable().scaledToFit()
                    } placeholder: {
                        Color.secondary.opacity(0.1).frame(height: 180)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { enlarged = true }
                    .accessibilityLabel("\(s.title) (Wikipedia image)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Makes the picture larger")
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 8) {
                            if let onProof { AskPill(title: "How sure is it?", icon: "checkmark.seal", spoken: "How sure is it?", action: onProof) }
                            if let onAsk { AskPill(action: onAsk) }
                        }
                        .lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .padding(10)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .fullScreenCover(isPresented: $enlarged) { PictureViewer(title: species.common, picture: url, credit: s.image) }
                    if let credit = s.image { Text(verbatim: credit.line).font(.caption).foregroundStyle(.secondary) }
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
            .buttonStyle(.borderless) // or a tap anywhere in this row opens its link (#233)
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

    @ViewBuilder private var sectionsView: some View {
        switch loaded {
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
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        case .notFound?, .offline?, .error?:
            EmptyView()
        }
    }
}
