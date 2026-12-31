import CoreLocation
import SwiftUI

/// The migration map (DECISIONS.md #218): the Americas in dots, and where a bird is expected through the year, from the
/// location model on the phone. Play it, or drag to a week. `bird`: the one to open on; without it, the next to arrive.
struct FlywayPage: View {
    let bird: Species?
    @State private var chosen: Species?
    /// Birds found by name (#222), the latest first; they stay in the row while the page is open.
    @State private var found: [Species] = []
    @State private var searching = false
    /// Weeks from now, with fractions while it plays.
    @State private var offset = 0.0
    @State private var playing = false
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    private let now = BirdNETWeek.of(.now) - 1

    private var model: FlywayModel { .shared }
    private var service: LocationService { .shared }
    private var scene: FlywayScene { .of(scheme) }
    private var time: Double { (Double(now) + offset).truncatingRemainder(dividingBy: Double(SeasonYear.weeks)) }
    private var week: Int { Int(time.rounded()) % SeasonYear.weeks }
    private var shown: Species? { chosen ?? bird ?? birds.first }
    private var ready: Bool {
        guard let shown, let track = model.tracks[shown.scientific] else { return false }
        return FlywayTrack.playable(track.scores.keys, from: now / FlywayTrack.weeksPerFrame)
    }

    /// The birds found by name and the page's own, then those that visit here: the next to arrive first, then those here
    /// now, the next to leave first.
    private var birds: [Species] {
        let visiting = model.year.map { year in
            (year.arriving(from: now) + year.leaving(from: now)).map {
                Species(index: -1, scientific: $0.bird.scientific, common: $0.bird.common, isBird: true)
            }
        } ?? []
        var seen = Set(visiting.map(\.scientific))
        return (found + (bird.map { [$0] } ?? [])).filter { seen.insert($0.scientific).inserted } + visiting
    }

    /// Those the map must work out besides the visitors.
    private var asked: [Species] { found + (bird.map { [$0] } ?? []) }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: Metrics.s2) {
                    if let map = FlywayMap.shared, !model.failed {
                        chart(map, in: geo.size)
                        controls
                        picker
                        Text("Estimated by BirdNET, not from sightings")
                            .font(.caption).foregroundStyle(scene.quiet).multilineTextAlignment(.center)
                    } else {
                        Text("The map could not be worked out. Go back and open it again.").card()
                    }
                }
                .padding(.horizontal, Metrics.s3)
                .padding(.bottom, Metrics.s3)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .background(scene.sea.ignoresSafeArea())
        .navigationTitle("Migration map")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Key(picked: service.picked, fix: service.location?.timestamp, asked: asked.map(\.scientific))) {
            if service.filterLocation == nil, service.isAllowed { _ = await service.currentLocation() }
            await model.load(asked, at: service.filterLocation, now: now)
        }
        .task(id: playing) { await play() }
        .onDisappear { playing = false }
        .sheet(isPresented: $searching) { FlywaySearchSheet(model: model, pick: show) }
    }

    /// A picked place is a new `CLLocation` each time it is read, so the place itself is what is watched.
    private struct Key: Equatable {
        let picked: LocationService.PickedPlace?
        let fix: Date?
        let asked: [String]
    }

    private func show(_ picked: Species) {
        if !asked.contains(where: { $0.scientific == picked.scientific }) { found.insert(picked, at: 0) }
        chosen = picked
    }

    /// The year in about twelve seconds, round and round until paused.
    private func play() async {
        guard playing else { return }
        var last = ContinuousClock.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 33))
            let next = ContinuousClock.now, passed = (next - last) / .seconds(1)
            last = next
            guard !Task.isCancelled else { return }
            // Without motion it steps two weeks at a time.
            offset = (offset + (reduceMotion ? 2 : passed * 4)).truncatingRemainder(dividingBy: Double(SeasonYear.weeks))
        }
    }

    // MARK: The map

    @ViewBuilder private func chart(_ map: FlywayMap, in size: CGSize) -> some View {
        let shape = (map.north - map.south + map.spacing) / (map.east - map.west + map.spacing)
        let big = textSize.isAccessibilitySize
        let width = min(size.width - 2 * Metrics.s3, 528)
        // Room for the controls and the row of birds under it.
        let height = max(300, min(width * shape, size.height - 215))
        let values = shown.flatMap { model.tracks[$0.scientific]?.values(at: time) }
        ZStack(alignment: .topTrailing) {
            FlywayDots(map: map, values: values ?? [], home: model.home, scene: scene)
                .frame(height: height)
            if !big {
                // The month over the Atlantic, the bird over the Pacific, where the map is empty.
                date.multilineTextAlignment(.trailing).padding(.top, Metrics.s2)
                words(values, map).frame(maxWidth: width * 0.47, maxHeight: .infinity, alignment: .bottomLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, Metrics.s2)
            }
        }
        .frame(height: height)
        if big { VStack(alignment: .leading) { date; words(values, map) }.frame(maxWidth: .infinity, alignment: .leading) }
    }

    private var date: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(["Early", "Middle of", "Late", "End of"][week % 4]).font(.subheadline.weight(.semibold)).foregroundStyle(scene.quiet)
            Text(SeasonYear.months[week / 4]).font(.system(.title2, weight: .heavy)).foregroundStyle(scene.ink)
            if week == now { Text("This week").font(.subheadline.weight(.semibold)).foregroundStyle(scene.ink) }
        }
        .accessibilityHidden(true) // the slider says it
    }

    @ViewBuilder private func words(_ values: [UInt8]?, _ map: FlywayMap) -> some View {
        if let shown {
            VStack(alignment: .leading, spacing: 4) {
                Text(shown.common).font(.system(.title2, weight: .heavy)).foregroundStyle(scene.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let home = model.home, let curve = model.curves[shown.scientific] {
                    Text(FlywayWords.here(curve, week: now)).font(.subheadline.weight(.semibold)).foregroundStyle(scene.ink)
                    // Not while it plays: it would change faster than it can be read.
                    if let values, !playing {
                        Text(FlywayWords.isHere(curve, week: week) ? "Expected near you \(offset.rounded() == 0 ? "now" : "then")"
                             : FlywayWords.middle(values, map: map, home: home, metric: locale.measurementSystem == .metric))
                            .font(.subheadline).foregroundStyle(scene.quiet)
                    }
                }
                if model.unknown.contains(shown.scientific) {
                    Text("BirdNET’s location model does not know this bird").font(.subheadline).foregroundStyle(scene.quiet)
                } else if values == nil {
                    HStack(spacing: 8) { ProgressView(); Text("Finding them…").font(.subheadline).foregroundStyle(scene.quiet) }
                } else if values?.contains(where: { $0 >= FlywayTrack.level }) == false, model.home == nil {
                    Text("Not expected in the Americas").font(.subheadline).foregroundStyle(scene.quiet)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            ProgressView()
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { playing.toggle() } label: {
                Group {
                    if ready || shown.map({ model.unknown.contains($0.scientific) }) == true { Image(systemName: playing ? "pause.fill" : "play.fill") } else {
                        ProgressView().tint(scene.onBird)
                    }
                }
                .font(.title3).foregroundStyle(scene.onBird)
                .frame(width: 48, height: 48)
                .background(Circle().fill(scene.bird))
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .accessibilityLabel(!ready ? "Working out the year" : playing ? "Pause" : "Play the year")
            VStack(spacing: 0) {
                Slider(value: Binding(get: { min(offset, Double(SeasonYear.weeks - 1)) }, set: { playing = false; offset = $0.rounded() }),
                       in: 0...Double(SeasonYear.weeks - 1), step: 1)
                    .tint(scene.bird)
                    .accessibilityLabel("Week")
                    .accessibilityValue(SeasonYear.when(week))
                YearMonths(now: now).padding(.horizontal, 14)
            }
        }
    }

    /// Search stays at the left while the birds scroll past it.
    private var picker: some View {
        HStack(alignment: .top, spacing: 6) {
            Button { playing = false; searching = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").font(.title3.weight(.bold)).foregroundStyle(scene.onBird)
                        .frame(width: 50, height: 50)
                        .background(Circle().fill(scene.bird))
                    Text("Search").font(.caption.weight(.bold)).foregroundStyle(scene.ink).lineLimit(1).fixedSize()
                }
                .frame(minWidth: 56)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search for a bird")
            .padding(.vertical, 3)
            row
        }
    }

    private var row: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 6) {
                    ForEach(birds, id: \.scientific) { b in
                        let on = b.scientific == shown?.scientific
                        Button { chosen = b } label: {
                            VStack(spacing: 4) {
                                BirdArt(shape: .of(b.common), plumage: Plumage.painted[b.scientific],
                                        pale: SpeciesColor(scientificName: b.scientific).color, width: 40)
                                    .frame(width: 50, height: 50)
                                    .background(Circle().fill(scene.chip))
                                    .overlay(Circle().stroke(on ? scene.bird : .clear, lineWidth: 3))
                                Text(b.common).font(.caption.weight(on ? .bold : .regular)).foregroundStyle(on ? scene.ink : scene.quiet)
                                    .lineLimit(2, reservesSpace: true).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                            }
                            .frame(width: textSize.isAccessibilitySize ? 130 : 84)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(b.common)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 3)
            }
            .onChange(of: birds.count) { if let shown { proxy.scrollTo(shown.scientific, anchor: .leading) } }
            // Closing the search: the bird picked may be anywhere in the row.
            .onChange(of: searching) { if !searching, let shown { proxy.scrollTo(shown.scientific, anchor: .leading) } }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The map's colours: a pale sea by day, a deep one at night.
private struct FlywayScene {
    let sea: LinearGradient, land: Color, bird: Color, onBird: Color, ink: Color, quiet: Color, chip: Color

    static func of(_ scheme: ColorScheme) -> FlywayScene {
        func sea(_ a: UInt32, _ b: UInt32) -> LinearGradient { LinearGradient(colors: [Color(hex: a), Color(hex: b)], startPoint: .top, endPoint: .bottom) }
        return scheme == .dark
            ? FlywayScene(sea: sea(0x0D2F36, 0x123F45), land: Color(hex: 0x1E5A62), bird: Color(hex: 0xFFD24A), onBird: Color(hex: 0x14261F),
                          ink: .white, quiet: Color(hex: 0xB9D2D2), chip: Color(hex: 0x56749E))
            : FlywayScene(sea: sea(0xDCEBEA, 0xC6DFDF), land: Color(hex: 0xA3C6C2), bird: Color(hex: 0xC4481C), onBird: .white,
                          ink: Color(hex: 0x17363A), quiet: Color(hex: 0x3F6064), chip: Color(hex: 0xF7B284))
    }
}

/// The dots: land small and quiet, the bird's larger and brighter the surer the model is.
private struct FlywayDots: View {
    let map: FlywayMap
    let values: [UInt8]
    let home: CLLocationCoordinate2D?
    let scene: FlywayScene

    var body: some View {
        Canvas { ctx, size in
            let k = min(size.width / (map.east - map.west + map.spacing), size.height / (map.north - map.south + map.spacing))
            let left = (size.width - (map.east - map.west) * k) / 2, gap = map.spacing * k
            func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: left + (x - map.west) * k, y: gap / 2 + (map.north - y) * k) }
            func circle(_ p: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r) }
            // One path for each shade, not one for each dot.
            var land = Path(), shades = [Path](repeating: Path(), count: 6)
            for (i, dot) in map.dots.enumerated() {
                let p = at(dot.x, dot.y), v = i < values.count ? Double(values[i]) / 255 : 0
                if v < 0.08 { land.addEllipse(in: circle(p, gap * 0.32)); continue }
                shades[min(5, Int(v * 6))].addEllipse(in: circle(p, gap * (0.33 + 0.14 * min(1, v / 0.8))))
            }
            ctx.fill(land, with: .color(scene.land))
            for (i, path) in shades.enumerated() where !path.isEmpty {
                ctx.fill(path, with: .color(scene.land))
                ctx.fill(path, with: .color(scene.bird.opacity([0.3, 0.5, 0.68, 0.82, 0.92, 1][i])))
            }
            if let home {
                let q = map.point(latitude: home.latitude, longitude: home.longitude), p = at(q.x, q.y)
                ctx.fill(Path(ellipseIn: circle(p, 8)), with: .color(.white))
                ctx.fill(Path(ellipseIn: circle(p, 5)), with: .color(Color(hex: 0x2F6FDE)))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(home == nil ? "Map of the Americas" : "Map of the Americas, with your place marked")
    }
}
