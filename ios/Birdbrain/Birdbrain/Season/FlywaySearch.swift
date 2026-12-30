import SwiftUI

/// Finds a bird for the migration map by its English or scientific name (DECISIONS.md #222). V3.0's list says "Sand
/// Martin" and "Rough-legged Buzzard"; V2.4's American names ("Bank Swallow", "Rough-legged Hawk") find them too.
nonisolated struct FlywaySearch: Sendable {
    struct Hit: Identifiable, Equatable, Sendable {
        let species: Species
        /// The other name that was typed, when it is not the bird's name here.
        let also: String?
        var id: String { species.scientific }
    }

    private struct Entry: Sendable {
        let species: Species
        /// Names as they are compared: the first is the bird's own, the rest are V2.4's.
        let names: [(shown: String, key: [UInt8])]
        let scientific: [UInt8]
    }

    private let entries: [Entry]

    /// `old`: V2.4's birds, `renamed`: V2.4's scientific names that V3.0 changed.
    init(_ species: [Species], old: [Species] = [], renamed: [String: String] = [:]) {
        let others = Dictionary(grouping: old) { renamed[$0.scientific] ?? $0.scientific }
        entries = species.map { s in
            var names = [(shown: s.common, key: Self.key(s.common))]
            for name in others[s.scientific]?.map(\.common) ?? [] {
                let key = Self.key(name)
                if !names.contains(where: { $0.key == key }) { names.append((name, key)) }
            }
            return Entry(species: s, names: names, scientific: Self.key(s.scientific))
        }
    }

    /// Lowercase, without accents or apostrophes; "Black-capped" is "black capped" and "Grey" is "gray".
    /// Every word has a space before it.
    static func key(_ s: String) -> [UInt8] {
        let words = SpeciesList.normalize(s).replacingOccurrences(of: "grey", with: "gray")
            .split(whereSeparator: { $0 == "-" || $0.isWhitespace })
        return Array(words.map { " " + $0 }.joined().utf8)
    }

    /// 0: starts with what was typed; 1: a later word does; 2: every word typed starts one of its words; 3: contains it.
    /// `query` and `words` start with a space, as every name does, so a word's start is found like any other text.
    private static func rank(_ name: [UInt8], _ query: [UInt8], _ words: [[UInt8]]) -> Int? {
        if let at = place(of: query[...], in: name) { return at == 0 ? 0 : 1 }
        if words.count > 1, words.allSatisfy({ place(of: $0[...], in: name) != nil }) { return 2 }
        return place(of: query.dropFirst(), in: name) == nil ? nil : 3
    }

    /// Bytes, not `String.contains`: 9,560 birds are looked through at every letter typed.
    private static func place(of part: ArraySlice<UInt8>, in name: [UInt8]) -> Int? {
        name.withUnsafeBytes { n in
            part.withUnsafeBytes { p in
                guard let base = n.baseAddress, let from = p.baseAddress, let hit = memmem(base, n.count, from, p.count) else { return nil }
                return base.distance(to: UnsafeRawPointer(hit))
            }
        }
    }

    /// The birds found, best first: those in `near` apart from the rest. Nothing typed: all of `near`, by name.
    func find(_ typed: String, near: Set<String>) -> (near: [Hit], elsewhere: [Hit]) {
        let query = Self.key(typed), words = query.split(separator: UInt8(ascii: " ")).map { [UInt8(ascii: " ")] + $0 }
        var found: [(rank: Int, hit: Hit)] = []
        for e in entries {
            if query.isEmpty {
                if near.contains(e.species.scientific) { found.append((0, Hit(species: e.species, also: nil))) }
                continue
            }
            var best: (rank: Int, also: String?)?
            for (i, name) in e.names.enumerated() {
                // A bird's own name before another bird's other name.
                if let r = Self.rank(name.key, query, words).map({ 2 * $0 + min(i, 1) }), r < best?.rank ?? .max { best = (r, i == 0 ? nil : name.shown) }
            }
            if best == nil, let r = Self.rank(e.scientific, query, words) { best = (r + 8, nil) }
            if let best { found.append((best.rank, Hit(species: e.species, also: best.also))) }
        }
        let hits = found.sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.hit.species.common < $1.hit.species.common }.map(\.hit)
        return (hits.filter { near.contains($0.id) }, hits.filter { !near.contains($0.id) })
    }
}

/// The search sheet: type a name, tap a bird, and the map shows it.
struct FlywaySearchSheet: View {
    let model: FlywayModel
    let pick: (Species) -> Void
    @State private var query: String
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    /// More than this many is not a list to read through: type more of the name.
    private static let most = 100

    init(model: FlywayModel, query: String = "", pick: @escaping (Species) -> Void) {
        self.model = model
        self.pick = pick
        _query = State(initialValue: query)
    }

    var body: some View {
        let found = model.search?.find(query, near: model.near)
        let blank = query.allSatisfy(\.isWhitespace)
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(palette.muted).accessibilityHidden(true)
                        TextField("Bird’s name", text: $query)
                            .focused($typing)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.search)
                        if !query.isEmpty {
                            Button { query = ""; typing = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(palette.muted) }
                                .buttonStyle(.borderless).accessibilityLabel("Clear")
                        }
                    }
                    if model.failed {
                        Text("The list of birds could not be loaded.").foregroundStyle(palette.muted)
                    } else if found == nil {
                        HStack(spacing: 8) { ProgressView(); Text("Loading the birds…").foregroundStyle(palette.muted) }
                    } else if let found, !blank, found.near.isEmpty, found.elsewhere.isEmpty {
                        Text("No bird found by that name.").foregroundStyle(palette.muted)
                    }
                }
                if let found {
                    birds(found.near, title: "Near you at some time of year")
                    birds(found.elsewhere, title: model.near.isEmpty ? "Birds" : "Elsewhere")
                }
            }
            .themedList()
            .scrollDismissesKeyboard(.immediately)
            .onAppear { typing = true }
            .task { await model.prepareSearch() }
            .navigationTitle("Find a bird")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    @ViewBuilder private func birds(_ hits: [FlywaySearch.Hit], title: String) -> some View {
        if !hits.isEmpty {
            Section {
                ForEach(hits.prefix(Self.most)) { hit in
                    Button { pick(hit.species); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hit.species.common).foregroundStyle(palette.text)
                            if let also = hit.also { Text("Also listed as \(also)").font(.caption).foregroundStyle(palette.muted) }
                            Text(hit.species.scientific).font(.caption).italic().foregroundStyle(palette.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                }
            } header: {
                Text(title)
            } footer: {
                if hits.count > Self.most { Text("Showing \(Self.most) of \(hits.count.formatted()). Type more of the name.") }
            }
        }
    }
}
