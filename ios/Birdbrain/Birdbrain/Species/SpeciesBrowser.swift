import SwiftData
import SwiftUI

/// Sightings › Species (DECISIONS.md #186; Sabih chose a switch inside Sightings over a sixth tab): the web app's
/// Species tab. A search box; "Spotted by Me / Friends" filters; birds that live near you at any time of year, or all
/// of them; ✓ on the ones you have heard. Each opens its species page. It never changes what Listen identifies.
struct SpeciesBrowser: View {
    @Query private var sightings: [SightingRecord]
    @AppStorage("birdbrain.species.showAll") private var showAll = false
    @AppStorage("birdbrain.species.spottedOnly") private var spottedOnly = false
    @State private var friendsOnly = false
    @State private var query = ""
    @State private var shown = 60
    @State private var species: [Species] = []
    @State private var loadError: String?
    @Environment(\.palette) private var palette
    private let local = LocalSpecies.shared
    private let friends = FriendsModel.shared
    private static let page = 60

    var body: some View {
        let scope = SpeciesList.scope(input)
        let results = query.trimmingCharacters(in: .whitespaces).isEmpty ? scope.shown : SpeciesList.search(scope.shown, query: query, limit: 500)
        let mine = spotted
        Group {
            Section {
                TextField("Search species by common or scientific name", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: query) { shown = Self.page }
                HStack(spacing: 8) {
                    Text("Spotted by").font(.footnote).foregroundStyle(palette.muted)
                    chip("✓ Me", count: scope.spottedCount, on: spottedOnly) { spottedOnly.toggle(); shown = Self.page }
                    if account.isApproved {
                        chip("👥 Friends", count: scope.friendsCount, on: scope.friendsOnly) { friendsOnly.toggle(); shown = Self.page }
                    }
                }
                if local.indices != nil {
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle("Show all species", isOn: $showAll).onChange(of: showAll) { shown = Self.page }
                        Text(showAll ? "On: every species, worldwide." : "Off: only birds found near you at any time of year.")
                            .font(.footnote).foregroundStyle(palette.muted)
                    }
                }
                if let note = scope.note {
                    Text(note).font(.footnote).foregroundStyle(scope.noteIsInfo ? palette.muted : palette.text)
                    if local.indices == nil && !(spottedOnly || scope.friendsOnly) && LocationService.shared.location == nil {
                        Button(StatusLine.noLocationLink) { Task { await locate(asking: true) } }
                            .font(.footnote.weight(.semibold)).buttonStyle(.borderless)
                    }
                }
                if let loadError { Text(loadError).font(.footnote).foregroundStyle(palette.error) }
            } header: {
                Text(species.isEmpty ? "Loading species list…" : scope.line + (query.isEmpty && results.count > shown ? " · showing \(shown)" : ""))
            } footer: {
                Text("Each bird’s square is its own colour, the same on the map. ✓ = you’ve spotted it (on this phone, or on any of "
                     + "your devices when you’re a signed-in member). Doesn’t change what Listen identifies.")
            }
            Section {
                if !species.isEmpty && results.isEmpty {
                    Text("No matches.").foregroundStyle(palette.muted)
                }
                if !query.isEmpty && !results.isEmpty {
                    Text("\(results.count.formatted()) species\(results.count > shown ? ", showing \(shown)" : "")")
                        .font(.footnote).foregroundStyle(palette.muted)
                }
                ForEach(results.prefix(shown)) { sp in
                    NavigationLink(value: sp) { row(sp, spotted: mine.contains(sp.scientific)) }
                }
                if results.count > shown {
                    Button("Show more") { shown += Self.page }.frame(maxWidth: .infinity)
                }
            }
        }
        .task { await load() }
        .task(id: LocationService.shared.location?.timestamp) { await locate(asking: false) }
    }

    private var account: Account { .shared }

    /// This phone's birds, and a member's birds from their other devices.
    private var spotted: Set<String> {
        var set = Set(sightings.map(\.scientific))
        if account.isApproved, let list = friends.birdList { set.formUnion(list.species.map(\.sci)) }
        return set
    }

    private var input: SpeciesList.Input {
        let all = species.filter { $0.isBird || AppSettings.shared.includeNonBird }
        let friendSpecies = Set(friends.spotted.keys)
        return SpeciesList.Input(
            all: all, local: local.indices,
            localNote: local.working ? "All species until your local list is ready…"
                : LocationService.shared.status == .denied ? "All species: no location (location is off for Birdbrain)."
                : "All species: no location.",
            showAll: showAll, spotted: spotted, spottedOnly: spottedOnly,
            friendSpecies: friendSpecies, friendsAvailable: account.isApproved, friendsOnly: friendsOnly,
            friendCount: Set(friends.spotted.values.flatMap { $0.map(\.name) }).count)
    }

    private func row(_ sp: Species, spotted: Bool) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4).fill(sp.color.color).frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(sp.common).foregroundStyle(palette.text)
                Text(sp.scientific).font(.caption).italic().foregroundStyle(palette.muted)
                if let by = friends.spotted[sp.scientific], !by.isEmpty {
                    Text(BirdList.describe(by)).font(.caption).foregroundStyle(palette.muted)
                }
            }
            Spacer()
            if spotted {
                Text("✓").font(.headline).foregroundStyle(palette.accent).accessibilityLabel("Spotted by you")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func chip(_ title: String, count: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(count.isEmpty ? title : "\(title) \(count)")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10).frame(minHeight: 32)
                .foregroundStyle(on ? palette.onAccent : palette.text)
                .background(Capsule().fill(on ? palette.accent : palette.surface2))
                .overlay(Capsule().stroke(palette.line))
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The running model's species (it loads the model if needed: the list is the model's own).
    private func load() async {
        guard species.isEmpty else { return }
        do {
            species = try await BirdModelHost.shared.run { $0.species }
        } catch {
            loadError = "The species list could not be loaded: \(error.localizedDescription)"
        }
    }

    /// The local list for where the phone is; asks for location only when the person tapped the link.
    private func locate(asking: Bool) async {
        let service = LocationService.shared
        if service.location == nil {
            guard asking || service.isAllowed else { return }
            _ = await service.currentLocation()
            if asking && service.location == nil && service.status == .denied {
                if let url = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(url) }
            }
        }
        if let here = service.location {
            await local.update(latitude: here.coordinate.latitude, longitude: here.coordinate.longitude)
        }
    }
}
