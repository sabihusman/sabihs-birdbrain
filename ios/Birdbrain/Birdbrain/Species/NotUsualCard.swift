import SwiftUI

/// The species page opened from Listen's "Not usual here" list (DECISIONS.md #140, #180), as the web app's
/// `src/ui/components/not-usual-card.ts`: why Listen held the bird back, and where it usually lives in Wikipedia's own
/// words (the first paragraph of the article's range or habitat section, as written).
nonisolated enum NotUsual {
    static let title = "Not usual where you are"
    static let why = "BirdNET doesn’t expect it near you at this time of year, which is why Listen said “Not usual here”. A video or a recording playing nearby is a common cause."
    static let whereTitle = "Where it usually lives"
    static let loading = "Looking it up on Wikipedia…"
    static let none = "Wikipedia’s article doesn’t say where it lives."
    static let offline = "Couldn’t reach Wikipedia. Where it lives shows once you’re online."

    enum WhereItLives: Equatable {
        case text(String, heading: String, url: String)
        case none(pageURL: String?)
        case offline
    }

    /// The first paragraph of the article's range or habitat section, as written (`whereItLives`).
    static func whereItLives(_ result: WikiClient.SectionsResult) -> WhereItLives {
        switch result {
        case .offline: return .offline
        case .notFound, .error: return .none(pageURL: nil)
        case .ok(let s):
            guard let hit = s.sections.first(where: { $0.kind == .habitat }) else { return .none(pageURL: s.pageURL) }
            let first = hit.text.split(separator: /\n\s*\n/, omittingEmptySubsequences: false).first
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            return first.isEmpty ? .none(pageURL: s.pageURL) : .text(first, heading: hit.heading, url: hit.url)
        }
    }
}

/// A bird pushed from the "Not usual here" list: its page with the card.
struct NotUsualBird: Hashable {
    let species: Species
}

/// The card, on the species page under the bird's name. `sections`: the page's Wikipedia sections, nil while loading.
struct NotUsualCard: View {
    let sections: WikiClient.SectionsResult?
    @Environment(\.palette) private var palette

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label(NotUsual.title, systemImage: "mappin.slash").font(.headline).foregroundStyle(palette.text)
                Text(NotUsual.why).foregroundStyle(palette.text)
                Text(NotUsual.whereTitle).font(.subheadline.weight(.semibold)).foregroundStyle(palette.text).padding(.top, 4)
                switch sections.map(NotUsual.whereItLives) {
                case nil:
                    Text(NotUsual.loading).font(.footnote).foregroundStyle(palette.muted)
                case .text(let text, let heading, let url)?:
                    Text(text).foregroundStyle(palette.text)
                    HStack(spacing: 4) {
                        Text("From Wikipedia, “\(heading)”.").foregroundStyle(palette.muted)
                        if let u = URL(string: url) { Link("Read more", destination: u) }
                    }
                    .font(.footnote)
                case .none(let pageURL)?:
                    HStack(spacing: 4) {
                        Text(NotUsual.none).foregroundStyle(palette.muted)
                        if let u = pageURL.flatMap(URL.init(string:)) { Link("Read the article", destination: u) }
                    }
                    .font(.footnote)
                case .offline?:
                    Text(NotUsual.offline).font(.footnote).foregroundStyle(palette.muted)
                }
            }
            .padding(.vertical, 4)
            .buttonStyle(.borderless) // or a tap anywhere in this row opens its link (#233)
            .accessibilityElement(children: .contain)
        }
    }
}
