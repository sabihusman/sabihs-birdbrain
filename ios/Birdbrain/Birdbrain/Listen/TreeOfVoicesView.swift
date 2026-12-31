import SwiftData
import SwiftUI

/// The tree of voices on Listen (DECISIONS.md #216): `TreeOfVoices`' birds on a tree at sunrise (light) or under the
/// moon (dark), the count above it and a card for one bird below. A tap on a bird shows its card, a tap on the card
/// its page.
struct TreeOfVoicesView: View {
    let model: ListenModel
    let height: CGFloat
    /// "How sure is it?" on the card of a bird heard today (#226).
    let onProof: (Species) -> Void
    @Query private var sightings: [SightingRecord]
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    /// The bird tapped; nil: the latest heard, else the likeliest.
    @State private var tapped: String?
    /// Dogs and engines, when Settings shows them: not for the tree.
    @State private var nonBirds: Set<String> = []
    private let dayStart: Date

    init(model: ListenModel, height: CGFloat, onProof: @escaping (Species) -> Void) {
        self.model = model
        self.height = height
        self.onProof = onProof
        let start = Calendar.current.startOfDay(for: .now)
        dayStart = start
        _sightings = Query(filter: #Predicate<SightingRecord> { $0.lastTime >= start }, sort: \.firstTime)
    }

    /// Where the feet stand: x in the width, y in the tree's height; `left`: looks to the left.
    static let spots: [(x: CGFloat, y: CGFloat, left: Bool)] = [
        (0.39, 0.16, true), (0.84, 0.26, true), (0.15, 0.24, false), (0.68, 0.14, false),
        (0.30, 0.41, false), (0.72, 0.43, true), (0.11, 0.54, false), (0.90, 0.57, true),
        (0.35, 0.67, true), (0.67, 0.71, false), (0.13, 0.82, false), (0.88, 0.85, true),
        (0.33, 0.98, false), (0.70, 1.0, true),
    ]
    private let top: CGFloat = 100, bottom: CGFloat = 118

    var body: some View {
        let heard = TreeOfVoices.heard(sightings.map { ($0.scientific, $0.common, $0.firstTime, $0.lastTime, $0.peakConfidence) },
                                       since: dayStart, nonBirds: nonBirds)
        let birds = TreeOfVoices.perched(expected: model.expected, heard: heard, day: WhatsNew.localDay(dayStart))
        let calling = model.isActive ? Set(model.current.map { BirdNames.v3($0.species).scientific }) : []
        let shown = selected(birds, calling: calling)
        let night = scheme == .dark
        let treeHeight = height - top - bottom
        GeometryReader { geo in
            let w = geo.size.width
            let birdWidth = min(84, max(56, min(w * 0.19, treeHeight * 0.24)))
            ZStack(alignment: .topLeading) {
                TreeScene(night: night, season: season, top: top, treeHeight: treeHeight, birdWidth: birdWidth)
                    .equatable()
                ForEach(birds) { bird in
                    let spot = Self.spots[bird.spot]
                    PerchedBird(bird: bird, left: spot.left, width: birdWidth, calling: calling.contains(bird.scientific),
                                selected: shown?.id == bird.id, night: night,
                                pale: Self.pale(night: night, onSnow: season == .winter && bird.spot >= TreeOfVoices.branches)) { tapped = bird.id }
                        .position(x: w * spot.x, y: top + treeHeight * spot.y - birdWidth * 0.32)
                        .transition(.opacity)
                }
                HStack(alignment: .top, spacing: Metrics.s2) {
                    // Smaller on a small iPhone, to leave the button its room.
                    header(heard: heard.count, onTree: birds.count { $0.heard != nil }, night: night)
                    Spacer(minLength: 0)
                    YearButton(ink: night ? .white : Color(hex: 0x14261F), fill: night ? Color(hex: 0x1B2E4A) : Color(hex: 0xFFE9D2))
                        .padding(.trailing, Metrics.s3).padding(.top, 10)
                }
                VStack {
                    Spacer()
                    card(shown, calling: shown.map { calling.contains($0.scientific) } ?? false)
                }
                .padding(Metrics.s3)
            }
            .animation(.easeInOut(duration: 0.6), value: birds.map(\.id))
        }
        .frame(height: height)
        .clipped()
        .onChange(of: heard.last?.scientific) { tapped = nil } // a new voice takes the card
        .task(id: PlaceKey(picked: LocationService.shared.picked, fix: LocationService.shared.location?.timestamp,
                           active: scenePhase == .active, listening: model.isActive)) {
            guard scenePhase == .active else { return }
            await model.prepareExpected()
            if nonBirds.isEmpty { nonBirds = Set(model.allSpecies.filter { !$0.isBird }.map(\.scientific)) }
        }
    }

    /// The pale birds' colour: lighter than the sky, and on snow darker than it (light) or lighter (night).
    private static func pale(night: Bool, onSnow: Bool) -> Color {
        night ? Color(hex: onSnow ? 0xC3D0E4 : 0x8498B8) : Color(hex: onSnow ? 0xD6B2AE : 0xFFF1DE)
    }

    private struct PlaceKey: Equatable {
        let picked: LocationService.PickedPlace?
        let fix: Date?
        let active: Bool, listening: Bool
    }

    private var season: TreeOfVoices.Season {
        .of(month: Calendar.current.component(.month, from: dayStart), latitude: LocationService.shared.filterLocation?.coordinate.latitude)
    }

    private func selected(_ birds: [TreeOfVoices.Perched], calling: Set<String>) -> TreeOfVoices.Perched? {
        if let tapped, let bird = birds.first(where: { $0.id == tapped }) { return bird }
        return birds.filter { $0.heard != nil }
            .max { ($0.heard!.last, $0.heard!.first) < ($1.heard!.last, $1.heard!.first) }
            ?? birds.max { ($0.chance ?? 0) < ($1.chance ?? 0) }
    }

    private func header(heard: Int, onTree: Int, night: Bool) -> some View {
        let words = TreeOfVoices.headline(heard: heard, expected: model.expected.count)
        return VStack(alignment: .leading, spacing: 2) {
            Text(words.0).font(.system(.title2, weight: .heavy)).lineSpacing(-2)
                .lineLimit(2).minimumScaleFactor(0.7)
            if let nearby = words.1 { Text(nearby).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7) }
            if heard > onTree { Text("\(heard - onTree) more in Sightings").font(.footnote.weight(.semibold)) }
        }
        .foregroundStyle(night ? .white : Color(hex: 0x14261F))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.leading, Metrics.s3).padding(.top, 14)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func card(_ bird: TreeOfVoices.Perched?, calling: Bool) -> some View {
        if let bird {
            let species = Species(index: -1, scientific: bird.scientific, common: bird.common, isBird: true)
            NavigationLink(value: species) {
                HStack(spacing: 12) {
                    BirdPicture(species: species)
                        .id(bird.scientific)
                        .frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 14))
                    TreeCardText(label: TreeOfVoices.label(bird), title: bird.common, line: TreeOfVoices.line(bird, calling: calling, everHeard: everHeard(bird.scientific)),
                                 best: TreeOfVoices.best(bird)) { onProof(species) }
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .card(padding: 12)
            }
            .buttonStyle(.plain)
        } else if LocationService.shared.filterLocation == nil {
            TreeCardText(title: "Which birds are around you?", line: "With your location or a place you pick, the tree shows birds you are likely to hear. Each one gets its colours when you hear it.")
                .card(padding: 14)
        } else {
            TreeCardText(title: "Finding your birds…", line: "Working out which birds to expect here this week.").card(padding: 14)
        }
    }

    private func everHeard(_ scientific: String) -> Bool {
        var d = FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.scientific == scientific })
        d.fetchLimit = 1
        return ((try? context.fetchCount(d)) ?? 0) > 0
    }
}

private struct TreeCardText: View {
    var label: String?
    let title: String, line: String
    var best: String?
    var onProof: () -> Void = {}
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let label { Text(label).font(.caption.weight(.bold)).foregroundStyle(palette.muted) }
            Text(title).font(.title3.weight(.bold)).foregroundStyle(palette.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(line).font(.subheadline).foregroundStyle(palette.muted).lineLimit(3).monospacedDigit()
            if let best {
                HStack(spacing: 10) {
                    Text(best).foregroundStyle(palette.muted).monospacedDigit()
                    // Taller to the finger than to the eye: the card keeps its height.
                    Button(action: onProof) {
                        Label("How sure is it?", systemImage: "checkmark.seal").fontWeight(.semibold).foregroundStyle(palette.accent)
                            .padding(.vertical, 12).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -12)
                }
                .font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A bird on its perch: the pale outline, and its colours over it once heard; rings while it calls.
private struct PerchedBird: View {
    let bird: TreeOfVoices.Perched
    let left: Bool
    let width: CGFloat
    let calling: Bool, selected: Bool, night: Bool
    let pale: Color
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = BirdShape.of(bird.common), plumage = Plumage.of(bird.scientific)
        let size = width * (bird.heard == nil ? 0.95 : 1.08) * plumage.size
        Button(action: action) {
            ZStack {
                if calling { CallingRings(width: width, still: reduceMotion) }
                ZStack {
                    BirdArt(shape: shape, pale: pale, width: size)
                        .opacity(bird.heard == nil ? 1 : 0)
                    BirdArt(shape: shape, plumage: plumage, width: size).opacity(bird.heard == nil ? 0 : 1)
                }
                .scaleEffect(x: left ? -1 : 1)
                // The feet stay on the branch whatever the bird's size.
                .offset(y: width * 0.32 - size * (BirdArt.feet - BirdArt.box.height / 2) / BirdArt.box.width)
                .animation(reduceMotion ? nil : .easeInOut(duration: 1.4), value: bird.heard == nil)
            }
            .frame(width: max(48, width), height: max(48, width))
            .overlay {
                if selected { Circle().stroke(night ? Color(hex: 0xFFD24A) : .white, lineWidth: 3).padding(-2) }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(bird.common)
        .accessibilityValue(calling ? "Calling now" : bird.heard != nil ? "Heard today" : "Not heard today. " + (bird.chance.map(TreeOfVoices.likelyText) ?? ""))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

private struct CallingRings: View {
    let width: CGFloat
    let still: Bool

    var body: some View {
        if still {
            Circle().stroke(Color(hex: 0xFFD24A), lineWidth: 3).frame(width: width * 1.25, height: width * 1.25)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                ZStack {
                    ForEach(0..<3) { i in
                        let p = (t / 1.8 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                        Circle().stroke(Color(hex: 0xFFD24A), lineWidth: 3)
                            .frame(width: width * (0.7 + 0.8 * p), height: width * (0.7 + 0.8 * p))
                            .opacity(1 - p)
                    }
                }
            }
        }
    }
}

/// The sky, hills and tree, drawn once per size, theme and season.
private struct TreeScene: View, Equatable {
    let night: Bool
    let season: TreeOfVoices.Season
    let top: CGFloat, treeHeight: CGFloat
    let birdWidth: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, ground = top + treeHeight * 0.93
            var random = Seeded(state: 9)
            func ellipse(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ hex: UInt32, _ opacity: Double = 1) {
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(Color(hex: hex, opacity: opacity)))
            }
            // Sky
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: night ? [Color(hex: 0x0E1830), Color(hex: 0x2B4368)] : [Color(hex: 0xE28780), Color(hex: 0xF7B284)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: ground)))
            if night {
                for _ in 0..<46 { ellipse(random.next(0, w), random.next(8, ground * 0.8), random.next(0.7, 1.7), 0xFFFFFF, random.next(0.4, 0.95)) }
                ellipse(w * 0.92, 86, 21, 0xF6E9C6)
                ellipse(w * 0.92 - 10, 81, 18, 0x15213C)
            } else {
                ellipse(w / 2, top + treeHeight * 0.5, min(w * 0.4, treeHeight * 0.46), 0xFFCB7E)
            }
            // Hills and ground, under snow in winter
            func hill(_ y: CGFloat, _ rise: CGFloat, _ hex: UInt32) {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addCurve(to: CGPoint(x: w, y: y - rise * 0.4), control1: CGPoint(x: w * 0.3, y: y - rise), control2: CGPoint(x: w * 0.6, y: y + rise * 0.7))
                p.addLine(to: CGPoint(x: w, y: h))
                p.addLine(to: CGPoint(x: 0, y: h))
                ctx.fill(p, with: .color(Color(hex: hex)))
            }
            let snow = season == .winter
            hill(ground - treeHeight * 0.1, 20, night ? 0x1B2E4A : snow ? 0xC99AA4 : 0xB06A70)
            // Trunk
            let bark = GraphicsContext.Shading.color(Color(hex: night ? 0x0B1220 : 0x4B2B3C))
            let x = w / 2, crown = top + treeHeight * 0.04
            var trunk = Path()
            trunk.move(to: CGPoint(x: x - 24, y: ground + 14))
            trunk.addCurve(to: CGPoint(x: x - 3, y: crown), control1: CGPoint(x: x - 8, y: ground - treeHeight * 0.2), control2: CGPoint(x: x - 8, y: crown + treeHeight * 0.4))
            trunk.addLine(to: CGPoint(x: x + 3, y: crown))
            trunk.addCurve(to: CGPoint(x: x + 24, y: ground + 14), control1: CGPoint(x: x + 9, y: crown + treeHeight * 0.4), control2: CGPoint(x: x + 9, y: ground - treeHeight * 0.2))
            ctx.fill(trunk, with: bark)
            // Every branch, taken or not
            for spot in TreeOfVoicesView.spots.prefix(TreeOfVoices.branches) {
                let feet = CGPoint(x: w * spot.x, y: top + treeHeight * spot.y)
                let side: CGFloat = feet.x > x ? 1 : -1
                let end = CGPoint(x: feet.x + side * birdWidth * 0.55, y: feet.y - 7)
                let leaves = (0..<7).map { _ in (random.next(-26, 16), random.next(-14, 12), random.next(0, .pi), Int(random.next(0, 2.99))) }
                var branch = Path()
                branch.move(to: CGPoint(x: x, y: min(feet.y + treeHeight * 0.13, ground - 6)))
                branch.addCurve(to: CGPoint(x: feet.x, y: feet.y + 3), control1: CGPoint(x: x + side * 16, y: feet.y + treeHeight * 0.06),
                                control2: CGPoint(x: feet.x - side * 34, y: feet.y + 4))
                branch.addQuadCurve(to: end, control: CGPoint(x: feet.x + side * birdWidth * 0.3, y: feet.y + 2))
                ctx.stroke(branch, with: bark, style: .init(lineWidth: 6.5, lineCap: .round))
                if snow {
                    // A few short twigs in place of leaves.
                    for l in leaves.prefix(2) {
                        var twig = Path()
                        twig.move(to: CGPoint(x: end.x - side * 8, y: end.y + 2))
                        twig.addLine(to: CGPoint(x: end.x + side * abs(l.0) * 0.5, y: end.y - 8 + l.1 * 0.8))
                        ctx.stroke(twig, with: bark, style: .init(lineWidth: 2.5, lineCap: .round))
                    }
                    continue
                }
                for l in leaves.prefix(season == .spring ? 4 : 7) {
                    var leaf = Path()
                    leaf.move(to: CGPoint(x: -9, y: 0))
                    leaf.addQuadCurve(to: CGPoint(x: 9, y: 0), control: CGPoint(x: 0, y: -10))
                    leaf.addQuadCurve(to: CGPoint(x: -9, y: 0), control: CGPoint(x: 0, y: 10))
                    let at = CGAffineTransform(translationX: end.x + side * (l.0 * 0.6 + 6), y: end.y + l.1).rotated(by: l.2)
                    ctx.fill(leaf.applying(at), with: .color(Color(hex: Self.leaf(season, l.3)).opacity(night ? 0.55 : 1)))
                }
            }
            hill(ground + 6, 14, night ? (snow ? 0x5A6E92 : 0x101C2C) : snow ? 0xF7EFEA : 0x2F5A48)
        }
        .accessibilityHidden(true)
    }

    private static func leaf(_ season: TreeOfVoices.Season, _ i: Int) -> UInt32 {
        switch season {
        case .spring: [0x9DB85A, 0x86A84C, 0xB5C96E][i]
        case .summer: [0x7B8F4A, 0x5F7A45, 0x97A552][i]
        default: [0xD9822B, 0xB8512A, 0xE0A93A][i]
        }
    }

    /// The same scatter every time (a small LCG).
    private struct Seeded {
        var state: UInt64
        mutating func next(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return low + (high - low) * CGFloat(state >> 40) / CGFloat(1 << 24)
        }
    }
}
