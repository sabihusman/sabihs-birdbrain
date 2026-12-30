import CoreLocation
import SwiftData
import SwiftUI

/// Where "Bird calendar" goes.
struct SeasonLink: Hashable {}

/// "Bird calendar", on the tree and in Focus (#223): to the birds' year here. Called "The year" until Sabih found that it
/// did not say what the button does.
struct YearButton: View {
    let ink: Color, fill: Color
    /// An outline where the button is nearly the colour behind it; the tree's sky is not.
    var line = Color.clear
    var body: some View {
        NavigationLink(value: SeasonLink()) {
            Label("Bird calendar", systemImage: "calendar")
                .font(.subheadline.weight(.bold)).lineLimit(1).fixedSize()
                .foregroundStyle(ink)
                .padding(.horizontal, 12).frame(minHeight: 36)
                .background(Capsule().fill(fill))
                .overlay(Capsule().stroke(line))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityLabel("Bird calendar: birds arriving and leaving here")
    }
}

/// "Bird calendar" as a row, where Focus shows birds in place of the Listen card (#224).
struct YearRow: View {
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationLink(value: SeasonLink()) {
            HStack(spacing: 12) {
                Image(systemName: "calendar").font(.title2).foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bird calendar").font(.body.weight(.bold)).foregroundStyle(palette.text)
                    Text("Who is arriving and leaving near you").font(.subheadline).foregroundStyle(palette.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(palette.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card(padding: 12)
    }
}

/// The birds' year here (DECISIONS.md #217): how many birds to expect through the next twelve months, as a hill to drag
/// along, and who arrives and who leaves next, each with its own curve. The year starts now, at the left.
struct SeasonPage: View {
    private enum Side { case arriving, leaving }

    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @Query private var sightings: [SightingRecord]
    @State private var side = Side.arriving
    /// Weeks from now, dragged to on the hill.
    @State private var offset = 0
    @State private var showsAll = false
    private let now = BirdNETWeek.of(.now) - 1
    private static let first = 14

    private var service: LocationService { .shared }
    private var model: SeasonModel { .shared }
    private var week: Int { (now + offset) % SeasonYear.weeks }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.s3) {
                if service.filterLocation == nil {
                    Text("See which birds are on their way to you, and which are about to go.").font(.title3.weight(.semibold))
                    LocationRecovery(title: service.isRefused ? "Location is off for Birdbrain." : "That depends on where you are.").card()
                } else if let year = model.year {
                    content(year)
                } else if model.failed {
                    Text("The year could not be worked out. Go back and open it again.").card()
                } else {
                    HStack(spacing: 12) { ProgressView(); Text("Working out the year here…").foregroundStyle(palette.muted) }.card()
                }
            }
            .padding(Metrics.s3)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(palette.page)
        .navigationTitle("Bird calendar")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Key(picked: service.picked, fix: service.location?.timestamp)) {
            if service.filterLocation == nil, service.isAllowed { _ = await service.currentLocation() }
            if let here = service.filterLocation { await model.load(at: here) }
        }
        .onChange(of: side) { showsAll = false }
    }

    private struct Key: Equatable {
        let picked: LocationService.PickedPlace?
        let fix: Date?
    }

    private var placeName: String? { service.picked?.shortName ?? NearTown.shared.name }

    @ViewBuilder private func content(_ year: SeasonYear) -> some View {
        let arriving = year.arriving(from: week), leaving = year.leaving(from: week)
        let heard = Set(sightings.map(\.scientific))
        VStack(alignment: .leading, spacing: 2) {
            let big = textSize.isAccessibilitySize
            let row = big ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            row {
                Text(offset == 0 ? "This week\(placeName.map { " near \($0)" } ?? "")" : SeasonYear.capitalised(SeasonYear.when(week)))
                    .foregroundStyle(palette.muted)
                if !big { Spacer() }
                if offset != 0 { Button("Back to this week") { offset = 0 }.foregroundStyle(palette.accent) }
            }
            .font(.subheadline.weight(.semibold))
            Text("\(year.counts[week]) birds to expect").font(.system(.title, weight: .heavy)).foregroundStyle(palette.text)
            // Always two lines, so the hill keeps still under the finger.
            let words = Text(summary(arriving, leaving)).font(.subheadline).foregroundStyle(palette.muted)
            if big { words } else { words.lineLimit(2, reservesSpace: true) }
        }
        YearHill(counts: year.counts, now: now, offset: $offset, latitude: service.filterLocation?.coordinate.latitude)
            .card(padding: 12)
        if let here = service.filterLocation?.coordinate, !year.birds.isEmpty,
           FlywayMap.shared?.covers(latitude: here.latitude, longitude: here.longitude) == true {
            NavigationLink { FlywayPage(bird: nil) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "globe.americas.fill").font(.title2).foregroundStyle(palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Where they are now").font(.body.weight(.bold)).foregroundStyle(palette.text)
                        Text("Watch each bird travel through the year").font(.subheadline).foregroundStyle(palette.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(palette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .card(padding: 12)
        }
        if year.birds.isEmpty {
            Text("The birds here stay all year.").card()
        } else {
            Picker("Which birds", selection: $side) {
                Text("Arriving").tag(Side.arriving)
                Text("Leaving").tag(Side.leaving)
            }
            .pickerStyle(.segmented)
            let moves = side == .arriving ? arriving : leaving
            let shown = showsAll ? moves : Array(moves.prefix(Self.first))
            if moves.isEmpty {
                Text(side == .arriving ? "Every bird that visits is here now." : "No visiting birds are here now.").foregroundStyle(palette.muted)
            }
            LazyVStack(alignment: .leading, spacing: Metrics.s2) {
                ForEach(SeasonYear.grouped(shown), id: \.week) { group in
                    HStack(alignment: .firstTextBaseline) {
                        Text(SeasonYear.capitalised(SeasonYear.when(group.week))).font(.headline).foregroundStyle(palette.text)
                        Spacer()
                        // From today, whatever week the hill is on.
                        Text(SeasonYear.distance(SeasonYear.ahead(from: now, to: group.week))).font(.subheadline).foregroundStyle(palette.muted)
                    }
                    .padding(.top, Metrics.s2)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    // The week's birds in one card, the months once under them.
                    VStack(spacing: 10) {
                        ForEach(group.moves) { move in
                            NavigationLink(value: Species(index: -1, scientific: move.bird.scientific, common: move.bird.common, isBird: true)) {
                                MoveRow(move: move, arriving: side == .arriving, isNew: !heard.contains(move.bird.scientific), now: now, offset: offset)
                            }
                            .buttonStyle(.plain)
                        }
                        YearMonths(now: now)
                    }
                    .card(padding: 12)
                }
            }
            if moves.count > shown.count {
                Button("Show all \(moves.count) birds") { showsAll = true }.buttonStyle(SecondaryButtonStyle())
            }
        }
        Text((year.allYear > 0 ? "\(year.allYear) more birds stay all year. " : "")
             + "From BirdNET’s location model, worked out on this phone. It is an estimate: birds usually arrive within two weeks of these dates, but leaving is harder to tell, and some go a month or more before the date shown.")
            .font(.footnote).foregroundStyle(palette.muted)
    }

    /// What happens in the chosen week itself.
    private func summary(_ arriving: [SeasonYear.Move], _ leaving: [SeasonYear.Move]) -> String {
        let inn = arriving.prefix { $0.ahead == 0 }.count, out = leaving.prefix { $0.ahead == 0 }.count
        let next = arriving.first.map { "Next to arrive: \($0.bird.common), \(SeasonYear.when($0.week))." }
        if inn > 0 { return "\(inn) arriving" + (out > 0 ? " · \(out) leaving" : "") }
        return [out > 0 ? "\(out) leaving." : nil, next].compactMap(\.self).joined(separator: " ")
    }
}

/// The number of birds through the year from now, coloured by season; tap or drag to look at a week.
private struct YearHill: View {
    let counts: [Int]
    let now: Int
    @Binding var offset: Int
    let latitude: Double?
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let points = YearAxis.points(counts.map(Double.init), now: now, in: geo.size, top: 14, max: Double(max(1, counts.max() ?? 1)))
                ZStack(alignment: .topLeading) {
                    YearAxis.area(points, base: h).fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
                    YearAxis.line(points).stroke(palette.text.opacity(0.55), style: .init(lineWidth: 2, lineJoin: .round))
                    let p = points[offset]
                    Rectangle().fill(palette.text).frame(width: 2, height: h - p.y).offset(x: p.x - 1, y: p.y)
                    Circle().fill(palette.card).stroke(palette.text, lineWidth: 3).frame(width: 16, height: 16).offset(x: p.x - 8, y: p.y - 8)
                }
                .contentShape(Rectangle())
                .gesture(SidewaysPan { pick($0, w) })
                .simultaneousGesture(SpatialTapGesture().onEnded { pick($0.location.x, w) })
            }
            .frame(height: 120)
            YearMonths(now: now)
        }
        .sensoryFeedback(.selection, trigger: offset)
        .accessibilityElement()
        .accessibilityLabel("Birds to expect through the year")
        .accessibilityValue("\(SeasonYear.when((now + offset) % SeasonYear.weeks)): \(counts[(now + offset) % SeasonYear.weeks]) birds")
        .accessibilityAdjustableAction { direction in
            offset = min(SeasonYear.weeks - 1, max(0, offset + (direction == .increment ? 1 : -1)))
        }
    }

    private func pick(_ x: CGFloat, _ width: CGFloat) {
        let next = min(SeasonYear.weeks - 1, max(0, Int((x / width * CGFloat(SeasonYear.weeks - 1)).rounded())))
        if next != offset { offset = next }
    }

    private var stops: [Gradient.Stop] {
        (0..<SeasonYear.weeks).map { i in
            let month = (now + i) % SeasonYear.weeks / 4 + 1
            let color: UInt32 = switch TreeOfVoices.Season.of(month: month, latitude: latitude) {
            case .winter: 0x8FB3D9
            case .spring: 0x8CC27A
            case .summer: 0xF2BE4A
            case .autumn: 0xDE7F45
            }
            return .init(color: Color(hex: color, opacity: scheme == .dark ? 0.75 : 0.9), location: Double(i) / Double(SeasonYear.weeks - 1))
        }
    }
}

/// A drag that only begins sideways, so a swipe up from the hill still scrolls the page (a `DragGesture` keeps it).
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let onMove: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if [.began, .changed].contains(recognizer.state) { onMove(context.converter.localLocation.x) }
    }
}

/// One bird: who, until when, and its year with the weeks it is here filled in.
private struct MoveRow: View {
    let move: SeasonYear.Move
    let arriving: Bool, isNew: Bool
    let now: Int, offset: Int
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let bird = move.bird
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                // A bird without painted plumage is a plain outline in its species colour, not a made-up plumage.
                BirdArt(shape: .of(bird.common), plumage: Plumage.painted[bird.scientific],
                        pale: SpeciesColor(scientificName: bird.scientific).color, width: 42)
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(Color(hex: scheme == .dark ? 0x56749E : 0xF7B284)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(bird.common).font(.body.weight(.bold)).foregroundStyle(palette.text).lineLimit(2)
                    Text(SeasonYear.line(move, arriving: arriving)).font(.subheadline).foregroundStyle(palette.muted)
                    if isNew { Text("New for you").font(.caption.weight(.semibold)).foregroundStyle(palette.accent) }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(palette.muted)
            }
            BirdYear(bird: bird, now: now, offset: offset).frame(height: 28).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct BirdYear: View {
    let bird: SeasonYear.Bird
    let now: Int, offset: Int
    @Environment(\.palette) private var palette

    var body: some View {
        let color = SpeciesColor(scientificName: bird.scientific).color
        Canvas { ctx, size in
            let points = YearAxis.points(bird.curve.map(Double.init), now: now, in: size, top: 3, max: 1)
            let area = YearAxis.area(points, base: size.height)
            ctx.fill(area, with: .color(color.opacity(0.18)))
            // The weeks it is here, each half a week either side of its point.
            let step = size.width / CGFloat(SeasonYear.weeks - 1)
            var here = Path()
            for i in 0..<SeasonYear.weeks where bird.isHere((now + i) % SeasonYear.weeks) {
                here.addRect(CGRect(x: CGFloat(i) * step - step / 2 - 0.2, y: 0, width: step + 0.4, height: size.height))
            }
            var inner = ctx
            inner.clip(to: here)
            inner.fill(area, with: .color(color.opacity(0.85)))
            ctx.stroke(YearAxis.line(points), with: .color(color), lineWidth: 1.5)
            let x = min(size.width - 1, max(1, points[offset].x))
            ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) }, with: .color(palette.text), lineWidth: 2)
        }
    }
}

/// The months under a year that starts now.
struct YearMonths: View {
    let now: Int
    @Environment(\.palette) private var palette

    var body: some View {
        Canvas { ctx, size in
            let step = size.width / CGFloat(SeasonYear.weeks - 1)
            for i in 0..<SeasonYear.weeks where (now + i) % 4 == 0 {
                let name = String(SeasonYear.months[(now + i) % SeasonYear.weeks / 4].prefix(1))
                // In the middle of its month; the last one can be cut short by the edge.
                let x = (CGFloat(i) + 1.5) * step
                guard x < size.width - 4 else { continue }
                ctx.draw(Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.muted), at: CGPoint(x: x, y: size.height / 2))
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// A year as a line across a width, from now at the left.
private enum YearAxis {
    static func points(_ values: [Double], now: Int, in size: CGSize, top: CGFloat, max: Double) -> [CGPoint] {
        values.indices.map { i in
            CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1),
                    y: size.height - (size.height - top) * CGFloat(values[(now + i) % values.count] / max))
        }
    }

    static func line(_ points: [CGPoint]) -> Path { Path { $0.addLines(points) } }

    static func area(_ points: [CGPoint], base: CGFloat) -> Path {
        Path {
            $0.addLines([CGPoint(x: points[0].x, y: base)] + points + [CGPoint(x: points.last!.x, y: base)])
            $0.closeSubpath()
        }
    }
}
