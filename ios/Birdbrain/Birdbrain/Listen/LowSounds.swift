import SwiftUI

/// The latest window's weaker matches under Listen's cards (the web app's `listen.ts`: "N more sounds below your
/// minimum · show", then rows "below your minimum" / "not expected here (location filter)"; #202).
nonisolated enum LowSounds {
    /// The web app's `LOW_FLOOR`: weaker than this is noise.
    static let floor: Float = 0.1
    static let belowMinimum = "below your minimum"
    static let notExpected = "not expected here (location filter)"
    static let hide = "Hide sounds below your minimum"

    struct Row: Identifiable {
        let detection: Detection
        var id: String { detection.species.scientific }
        var subtitle: String { detection.inRange ? LowSounds.belowMinimum : LowSounds.notExpected }
    }

    /// How many the line counts: in range, from the floor up to the minimum (birds only unless non-birds are on).
    static func count(_ ranked: [Detection], threshold: Float, includeNonBird: Bool) -> Int {
        ranked.filter { $0.confidence < threshold && $0.confidence >= floor && $0.inRange && (includeNonBird || $0.species.isBird) }.count
    }

    /// The rows once shown: every match from the floor up to the minimum, in range or not, not already shown above.
    static func rows(_ ranked: [Detection], threshold: Float, includeNonBird: Bool, shown: Set<String>) -> [Row] {
        ranked.filter { $0.confidence < threshold && $0.confidence >= floor && !shown.contains($0.species.scientific)
                        && (includeNonBird || $0.species.isBird) }
            .map(Row.init)
    }

    static func toggle(count: Int, open: Bool) -> String {
        open ? hide : "\(count) more sound\(count == 1 ? "" : "s") below your minimum · show"
    }
}

/// One weaker match: colour, names with the reason under them, confidence. A bird held back by the location filter
/// opens its page with the "Not usual here" card, as the web app's chip with `notUsual`.
struct LowSoundRow: View {
    let row: LowSounds.Row
    @Environment(\.palette) private var palette

    var body: some View {
        let d = row.detection
        Group {
            if d.inRange {
                NavigationLink(value: d.species) { label }
            } else {
                NavigationLink(value: NotUsualBird(species: d.species)) { label }
            }
        }
        .buttonStyle(.plain)
    }

    private var label: some View {
        let d = row.detection
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3).fill(d.species.color.color).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.species.common).foregroundStyle(palette.text)
                Text(d.species.scientific).font(.caption).italic().foregroundStyle(palette.muted)
                Text(row.subtitle).font(.caption).foregroundStyle(palette.muted)
            }
            Spacer()
            Text("\(Int((d.confidence * 100).rounded()))%").monospacedDigit().foregroundStyle(palette.text)
        }
        .opacity(d.inRange ? 1 : 0.7)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
