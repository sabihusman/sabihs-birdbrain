import SwiftUI

/// The Listen layouts (the web app's `ListenLayout`, DECISIONS.md #40, #59, #83, #110; on the iPhone #172):
/// Consolidated (panel on top, results below), Focus (one big card for the latest bird, the controls above the tab
/// bar), the iPhone's own Tree (the birds to expect today, coloured in as they are heard; #216) and, for approved
/// members, BirdAmp (a Winamp-style player and playlist).
nonisolated enum ListenLayout: String, CaseIterable, Identifiable, Sendable {
    case consolidated
    case focus
    case tree
    case birdamp

    var id: String { rawValue }

    var name: String {
        switch self {
        case .consolidated: "Consolidated"
        case .focus: "Focus"
        case .tree: "Tree"
        case .birdamp: "BirdAmp"
        }
    }

    /// The sheet's one line (the web app's `SHORT_DESCRIPTION`).
    var summary: String {
        switch self {
        case .consolidated: "Panel on top, results below"
        case .focus: "One big card for the latest bird"
        case .tree: "Today’s birds, heard and expected"
        case .birdamp: "Winamp player + library"
        }
    }

    var membersOnly: Bool { self == .birdamp }

    /// The layouts this person may pick: BirdAmp only for approved members.
    static func offered(approved: Bool) -> [ListenLayout] { allCases.filter { approved || !$0.membersOnly } }

    /// What Listen shows for a stored choice: BirdAmp falls back to Focus for anyone not approved, and the choice is
    /// kept, so signing in brings it back (the web app's `effectiveLayout`).
    static func effective(_ chosen: ListenLayout, approved: Bool) -> ListenLayout {
        chosen.membersOnly && !approved ? .focus : chosen
    }

    /// Whether this person may pick BirdAmp: an approved member, or in debug builds `-birdbrain.debugBirdAmp YES`, so
    /// the simulator can show it without an account (never in the App Store build).
    @MainActor static func memberAccess(_ account: Account) -> Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "birdbrain.debugBirdAmp") { return true }
        #endif
        return account.isApproved
    }

    /// The words on the button: "Layout: Focus".
    var buttonText: String { "Layout: \(name)" }

    static let sheetIntro = "How the Listen screen is arranged. Change it any time."
}

/// A layout's picture: the web app's phone wireframes (52×73), or BirdAmp's gold bolt on a white tile.
struct LayoutArt: View {
    let layout: ListenLayout
    var width: CGFloat = 20
    @Environment(\.palette) private var palette

    var body: some View {
        let scale = width / 52
        let height = width * 73 / 52
        Group {
            if layout == .birdamp {
                RoundedRectangle(cornerRadius: width * 0.18)
                    .fill(.white)
                    .overlay(Image(systemName: "bolt.fill").font(.system(size: width * 0.62, weight: .bold))
                        .foregroundStyle(Color(hex: 0xE0A800)))
                    .frame(width: width * 0.95, height: width * 0.95)
            } else {
                Canvas { ctx, _ in
                    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
                        Path(roundedRect: CGRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale), cornerRadius: r * scale)
                    }
                    ctx.stroke(box(1, 1, 50, 71, 7), with: .color(palette.muted), lineWidth: max(1, 2 * scale))
                    let panel = GraphicsContext.Shading.color(palette.accent)
                    let row = GraphicsContext.Shading.color(palette.muted.opacity(0.55))
                    if layout == .consolidated {
                        ctx.fill(box(6, 8, 40, 20, 3), with: panel)
                        ctx.fill(box(6, 33, 40, 8, 2), with: row)
                        ctx.fill(box(6, 45, 40, 8, 2), with: row)
                        ctx.fill(box(6, 57, 40, 4, 2), with: row)
                    } else if layout == .tree {
                        var branches = Path()
                        for (from, to) in [((26, 52), (26, 14)), ((26, 40), (12, 30)), ((26, 32), (40, 22)), ((26, 46), (40, 40))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                            branches.move(to: CGPoint(x: from.0 * scale, y: from.1 * scale))
                            branches.addLine(to: CGPoint(x: to.0 * scale, y: to.1 * scale))
                        }
                        ctx.stroke(branches, with: row, style: .init(lineWidth: max(1, 3 * scale), lineCap: .round))
                        for (x, y) in [(12, 25), (40, 17), (40, 35), (26, 11)] as [(CGFloat, CGFloat)] {
                            ctx.fill(box(x - 4, y - 4, 8, 8, 4), with: panel)
                        }
                        ctx.fill(box(6, 55, 40, 7, 3), with: panel)
                    } else {
                        ctx.stroke(box(6, 8, 40, 42, 4), with: row, lineWidth: max(1, 1.5 * scale))
                        ctx.fill(box(10, 12, 32, 20, 3), with: panel)
                        ctx.fill(box(10, 36, 24, 4, 2), with: row)
                        ctx.fill(box(10, 43, 16, 3, 1.5), with: row)
                        ctx.fill(box(6, 55, 40, 7, 3), with: panel)
                    }
                    ctx.fill(box(6, 65, 40, 3, 1.5), with: row)
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

/// Listen's layout button (the web app's `layoutBubble`, #101, #131): a pill at the bottom right reading
/// "Layout: Focus" beside the layout's picture. A tap opens the sheet; shown only when not listening.
struct LayoutButton: View {
    let layout: ListenLayout
    let approved: Bool
    @Binding var chosen: ListenLayout
    @State private var open = false
    @Environment(\.palette) private var palette

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 8) {
                LayoutArt(layout: layout, width: 14)
                Text(layout.buttonText).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(palette.text)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Capsule().fill(palette.card))
            .overlay(Capsule().stroke(palette.line))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Listen layout: \(layout.name). Change")
        .sheet(isPresented: $open) {
            LayoutSheet(current: layout, approved: approved, chosen: $chosen)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// The sheet: each layout with its picture, name and one line; a tap switches the page behind at once and the
/// sheet stays open so the tick is seen; Done or ✕ closes it.
struct LayoutSheet: View {
    let current: ListenLayout
    let approved: Bool
    @Binding var chosen: ListenLayout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.s3) {
            HStack {
                Text("Listen layout").font(.title2.weight(.bold)).foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                }
                .foregroundStyle(palette.muted)
                .accessibilityLabel("Close")
            }
            Text(ListenLayout.sheetIntro).font(.subheadline).foregroundStyle(palette.muted)
            VStack(spacing: Metrics.s2) {
                ForEach(ListenLayout.offered(approved: approved)) { option in
                    let on = option == current
                    Button { chosen = option } label: {
                        HStack(spacing: Metrics.s3) {
                            LayoutArt(layout: option, width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.name).font(.headline).foregroundStyle(palette.text)
                                Text(option.summary).font(.subheadline).foregroundStyle(palette.muted)
                            }
                            Spacer()
                            if on { Image(systemName: "checkmark").font(.headline).foregroundStyle(palette.accent) }
                        }
                        .padding(Metrics.s3)
                        .frame(minHeight: 60)
                        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(on ? palette.surface2 : palette.card))
                        .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).stroke(on ? palette.accent : palette.line))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                }
            }
            Spacer(minLength: 0)
            Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(Metrics.s4)
        .background(palette.page)
    }
}
