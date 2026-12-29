import MapKit
import SwiftUI

/// The words of the place picker (the web app's `RECOVERY_TEXT`, #105, #190), made true for the iPhone app.
nonisolated enum PlacePicking {
    static let worldTitle = "Showing every species in the world."
    static let worldBody = "Share your location, or pick a place, to see the birds found there."
    static let blockedShort = "Location is off for Birdbrain, so this shows every species in the world."
    static let blockedSteps = "To allow it: Settings › Privacy & Security › Location Services › Sabih’s Birdbrain › While Using the App."
    static let finding = "Finding your location…"
    static let privacy = "The name you type goes to Apple Maps to find the place. Only the place you choose is kept, on this phone."

    /// What a search result is called once picked: the town with its region ("Ithaca, NY", "Helsinki, Finland"),
    /// else the place's own name.
    static func name(title: String?, cityWithContext: String?) -> String? {
        if let c = cityWithContext?.trimmingCharacters(in: .whitespaces), !c.isEmpty { return c }
        if let t = title?.trimmingCharacters(in: .whitespaces), !t.isEmpty { return t }
        return nil
    }

    /// At least two letters (the web app's `too-short`).
    static func isSearchable(_ query: String) -> Bool { query.trimmingCharacters(in: .whitespaces).count >= 2 }
}

/// Species with no location (the web app's location banner): "Use my location" and "Pick a place"; with a picked
/// place, "📍 Ithaca, NY · Change" and a way back to the phone's location.
struct LocationRecovery: View {
    /// In place of "… shows every species in the world", on a page that shows none without a place (#217).
    var title: String?
    @State private var picking = false
    @Environment(\.palette) private var palette
    private var service: LocationService { .shared }

    var body: some View {
        Group {
            if let place = service.picked {
                HStack(spacing: 6) {
                    Text("📍 \(place.name)").font(.footnote)
                    Button("Change") { picking = true }.font(.footnote.weight(.semibold)).buttonStyle(.borderless)
                }
            } else if service.location == nil {
                if service.status == .locating {
                    Text(PlacePicking.finding).font(.footnote).foregroundStyle(palette.muted)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title ?? (service.isRefused ? PlacePicking.blockedShort : PlacePicking.worldTitle)).font(.footnote.weight(.semibold))
                        Text(service.isRefused ? PlacePicking.blockedSteps : PlacePicking.worldBody).font(.footnote).foregroundStyle(palette.muted)
                        HStack(spacing: 10) {
                            Button(service.isRefused ? "Open Settings" : "Use my location") { useMyLocation() }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                            Button("Pick a place") { picking = true }.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $picking) { PlacePickerSheet() }
    }

    private func useMyLocation() {
        if service.isRefused {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            return
        }
        Task { _ = await service.currentLocation() }
    }
}

/// The town search: one search per tap of Search (as the web app), results to pick from, and the way back to the
/// phone's location when a place is picked.
struct PlacePickerSheet: View {
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var status: String?
    @State private var searching = false
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    private var service: LocationService { .shared }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Town or city", text: $query)
                            .focused($typing)
                            .textInputAutocapitalization(.words).autocorrectionDisabled()
                            .submitLabel(.search).onSubmit { Task { await search() } }
                        Button("Search") { Task { await search() } }
                            .buttonStyle(.borderedProminent).controlSize(.small).disabled(searching)
                    }
                    if let status { Text(status).font(.footnote).foregroundStyle(palette.muted) }
                } footer: {
                    Text(PlacePicking.privacy)
                }
                if !results.isEmpty {
                    Section {
                        ForEach(Array(results.enumerated()), id: \.offset) { _, item in
                            Button { choose(item) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name ?? "Unnamed place").foregroundStyle(palette.text)
                                    // The full address tells two places of one name apart ("Ithaca, NY, United States").
                                    if let detail = item.address?.fullAddress ?? item.addressRepresentations?.cityWithContext, detail != item.name {
                                        Text(detail).font(.caption).foregroundStyle(palette.muted)
                                    }
                                }
                            }
                        }
                    }
                }
                if service.picked != nil {
                    Section {
                        Button("Use my location instead") {
                            service.pick(nil)
                            Task { _ = await service.currentLocation() }
                            dismiss()
                        }
                    } footer: {
                        Text("Now: \(service.picked?.name ?? "")")
                    }
                }
            }
            .themedList()
            .onAppear { typing = true }
            .navigationTitle("Pick a place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func search() async {
        guard PlacePicking.isSearchable(query) else { status = "Type at least two letters."; return }
        searching = true
        status = "Searching…"
        results = []
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.address]
        do {
            let found = try await MKLocalSearch(request: request).start().mapItems
            results = Array(found.prefix(8))
            status = results.isEmpty ? "No place found by that name." : nil
        } catch {
            let code = (error as? MKError)?.code
            status = code == .placemarkNotFound ? "No place found by that name." : "Searching needs a connection."
        }
    }

    private func choose(_ item: MKMapItem) {
        guard let name = PlacePicking.name(title: item.name, cityWithContext: item.addressRepresentations?.cityWithContext) else { return }
        service.pick(.init(name: name, latitude: item.location.coordinate.latitude, longitude: item.location.coordinate.longitude))
        dismiss()
    }
}
