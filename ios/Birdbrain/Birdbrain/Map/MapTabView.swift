import MapKit
import SwiftData
import SwiftUI

/// The Map tab (DECISIONS.md #155), as the web app's (`src/ui/views/map.ts`, #72, #73): every located sighting as a
/// dot in its bird's colour, then a Birds | Places switch with a card per bird or per 1 km area. A card zooms the map
/// to its sightings and fades the rest (a place also gets its dashed 1 km circle); tapping it again lets go. A dot opens
/// its sighting.
struct MapTabView: View {
    enum Cards: String, CaseIterable { case birds = "Birds", places = "Places" }

    @Query(sort: \SightingRecord.lastTime, order: .reverse) private var sightings: [SightingRecord]
    @AppStorage("birdbrain.map.cards") private var cards: Cards = .birds
    @State private var chosenBird: String?
    @State private var chosenPlace: String?
    @State private var camera: MapCameraPosition = .automatic
    @State private var names = PlaceNames()
    @State private var path: [String] = []
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if located.isEmpty {
                    VStack(alignment: .leading) {
                        PageTitle("Map")
                        ContentUnavailableView("No sightings on the map yet", systemImage: "map",
                                               description: Text("Sightings saved with a location show here."))
                    }
                    .padding(Metrics.s3)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            PageTitle("Map")
                            map.frame(height: 340).clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius))
                                .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius).stroke(palette.line))
                            Text("Dots are sightings in each bird’s colour. Tap a dot for its sighting.")
                                .font(.footnote).foregroundStyle(palette.muted)
                            Picker("Cards under the map", selection: $cards) {
                                ForEach(Cards.allCases, id: \.self) { Text($0.rawValue) }
                            }
                            .pickerStyle(.segmented)
                            if cards == .birds { birdCards } else { placeCards }
                        }
                        .padding()
                    }
                }
            }
            .background(palette.page)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                if let s = sightings.first(where: { $0.id == id }) { SightingDetailView(sighting: s) }
            }
            .onChange(of: cards) { chosenBird = nil; chosenPlace = nil; fit(located) }
            .onAppear { if cards == .places { names.lookUp(areas.map(\.cell)) } }
            .onChange(of: cards == .places) { if cards == .places { names.lookUp(areas.map(\.cell)) } }
        }
    }

    // MARK: Map

    private var map: some View {
        Map(position: $camera) {
            ForEach(located) { s in
                Annotation(s.common, coordinate: s.coordinate, anchor: .center) {
                    Circle()
                        .fill(SpeciesColor(scientificName: s.scientific).color)
                        .stroke(.white, lineWidth: 1.5)
                        .frame(width: chosen(s) ? 18 : 14, height: chosen(s) ? 18 : 14)
                        .opacity(faded(s) ? 0.3 : 0.95)
                        .onTapGesture { path.append(s.id) }
                        .accessibilityLabel("\(s.common), \(s.lastTime.formatted(date: .abbreviated, time: .shortened))")
                        .accessibilityAddTraits(.isButton)
                }
                .annotationTitles(.hidden)
            }
            if let area = areas.first(where: { $0.id == chosenPlace }) {
                MapCircle(center: CLLocationCoordinate2D(latitude: area.latitude, longitude: area.longitude), radius: Areas.radius)
                    .foregroundStyle(.clear)
                    .stroke(palette.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }

    private var located: [SightingRecord] { sightings.filter(\.hasPosition) }

    private func chosen(_ s: SightingRecord) -> Bool {
        if let chosenBird { return s.scientific == chosenBird }
        if let chosenPlace { return areaIds[chosenPlace]?.contains(s.id) ?? false }
        return false
    }

    private func faded(_ s: SightingRecord) -> Bool { (chosenBird != nil || chosenPlace != nil) && !chosen(s) }

    /// Zooms to the given sightings (and, for a place, its whole circle).
    private func fit(_ list: [SightingRecord], circle: Areas.Area? = nil) {
        var rect = MKMapRect.null
        for s in list {
            let p = MKMapPoint(s.coordinate)
            rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 0, height: 0))
        }
        if let circle {
            let c = MKMapPoint(CLLocationCoordinate2D(latitude: circle.latitude, longitude: circle.longitude))
            let r = Areas.radius * MKMapPointsPerMeterAtLatitude(circle.latitude)
            rect = rect.union(MKMapRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
        guard !rect.isNull else { return }
        // At least about 1 km across, so a single sighting is not shown at street level.
        let minSide = 1000 * MKMapPointsPerMeterAtLatitude(list.first?.latitude ?? 0)
        if rect.width < minSide || rect.height < minSide {
            rect = rect.insetBy(dx: -(max(0, minSide - rect.width) / 2), dy: -(max(0, minSide - rect.height) / 2))
        }
        withAnimation { camera = .rect(rect.insetBy(dx: -rect.width * 0.2, dy: -rect.height * 0.2)) }
    }

    // MARK: Birds

    private struct BirdGroup: Identifiable {
        let scientific: String
        let common: String
        let sightings: [SightingRecord]
        var id: String { scientific }
    }

    /// One card per bird, most sightings first, then the most recent.
    private var birds: [BirdGroup] {
        Dictionary(grouping: located, by: \.scientific)
            .map { BirdGroup(scientific: $0.key, common: $0.value[0].common, sightings: $0.value) }
            .sorted { $0.sightings.count != $1.sightings.count ? $0.sightings.count > $1.sightings.count
                                                              : $0.sightings[0].lastTime > $1.sightings[0].lastTime }
    }

    private var birdCards: some View {
        LazyVStack(spacing: 8) {
            ForEach(birds) { b in
                card(selected: chosenBird == b.scientific) {
                    chosenBird = chosenBird == b.scientific ? nil : b.scientific
                    fit(chosenBird == nil ? located : b.sightings)
                } content: {
                    Circle().fill(SpeciesColor(scientificName: b.scientific).color).frame(width: 14, height: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.common)
                        Text("\(b.sightings.count) sighting\(b.sightings.count == 1 ? "" : "s") · last \(b.sightings[0].lastTime.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Places

    private var areas: [Areas.Area] {
        Areas.group(located.map {
            Areas.Point(id: $0.id, scientific: $0.scientific, latitude: $0.latitude, longitude: $0.longitude,
                        firstTime: $0.firstTime, lastTime: $0.lastTime)
        })
    }

    private var areaIds: [String: Set<String>] {
        Dictionary(uniqueKeysWithValues: areas.map { ($0.id, Set($0.points.map(\.id))) })
    }

    private var placeCards: some View {
        let common = Dictionary(located.map { ($0.scientific, $0.common) }, uniquingKeysWith: { a, _ in a })
        return LazyVStack(spacing: 8) {
            ForEach(areas) { a in
                card(selected: chosenPlace == a.id) {
                    chosenPlace = chosenPlace == a.id ? nil : a.id
                    let ids = Set(a.points.map(\.id))
                    fit(chosenPlace == nil ? located : located.filter { ids.contains($0.id) }, circle: chosenPlace == nil ? nil : a)
                } content: {
                    VStack(alignment: .leading, spacing: 4) {
                        let name = names.names[a.cell.key]
                        Text(name?.title ?? Areas.formatNear(a.cell))
                        if let line2 = name?.line2, !line2.isEmpty {
                            Text(line2).font(.caption).foregroundStyle(.secondary)
                        } else if name == nil && !names.nameless.contains(a.cell.key) {
                            Text("Looking up the name…").font(.caption).foregroundStyle(.tertiary)
                        }
                        HStack(spacing: 4) {
                            ForEach(a.species.prefix(6), id: \.self) { sci in
                                Circle().fill(SpeciesColor(scientificName: sci).color).frame(width: 10, height: 10)
                                    .accessibilityLabel(common[sci] ?? sci)
                            }
                            Text("\(a.points.count) sighting\(a.points.count == 1 ? "" : "s") · \(a.species.count) bird\(a.species.count == 1 ? "" : "s")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func card(selected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 12) { content(); Spacer(minLength: 0) }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(palette.text)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(selected ? palette.surface2 : palette.card))
                .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).stroke(selected ? palette.accent : palette.line, lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension SightingRecord {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude ?? 0, longitude: longitude ?? 0) }
}
