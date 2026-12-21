import SwiftData
import SwiftUI

/// The words of "Remove from my birds" (the web app's `src/ui/remove-birds-text.ts`, DECISIONS.md #138, #179).
nonisolated enum RemoveBirds {
    static let button = "Remove from my birds"
    static let confirm = "Remove"

    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }

    /// "a, b and c".
    static func listNames(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    static func title(_ common: String) -> String { "Remove the \(common) from your birds?" }

    /// What else goes, as the web app's `extras`: "2 auto-saved clips and its sound clip", or "".
    static func extras(_ plan: SightingStore.RemovalPlan, clipWord: String = "its sound clip") -> String {
        var parts: [String] = []
        if plan.autoClips > 0 { parts.append(count(plan.autoClips, "auto-saved clip")) }
        if plan.speciesClip { parts.append(clipWord) }
        return listNames(parts)
    }

    // Deleting a recording from a listen that heard the same birds at other times (the web app's `listenRemovalText`).

    /// Counted in 3 s windows ("times"), as the web app: the sightings often hold the recording's own window too.
    static func listenLines(_ plan: SightingStore.RemovalPlan, birds: [String]) -> [String] {
        let more = extras(plan, clipWord: "a sound clip")
        return [
            "The same listen heard the \(listNames(birds)) \(count(plan.detections, "more time"))\(more.isEmpty ? "" : ", with \(more)").",
            "If they were not real birds (a video or a recording playing nearby), remove them too.",
        ]
    }

    static func listenBoth(_ birds: [String]) -> String { "Delete it and the rest of that listen’s \(listNames(birds))" }

    static func lines(_ plan: SightingStore.RemovalPlan) -> [String] {
        let more = extras(plan).isEmpty ? "" : " and \(extras(plan))"
        return [
            "Takes away \(count(plan.sightings, "sighting"))\(more) on this phone, for example after a bird video played nearby.",
            "Recordings you made or imported stay; analysing one again can find it again.",
        ]
    }

    /// After it ran: "Removed 3 sightings and 2 auto-saved clips."
    static func done(_ plan: SightingStore.RemovalPlan) -> String {
        "Removed \(count(plan.sightings, "sighting"))\(extras(plan).isEmpty ? "" : " and \(extras(plan))")."
    }
}

/// The species page's button, its question and the removal (members' shared bird list is sent again after it).
struct RemoveBirdButton: View {
    let species: Species
    /// The button shows while the bird has sightings; the line saying what went stays after.
    let hasSightings: Bool
    @Environment(\.modelContext) private var context
    @State private var plan: SightingStore.RemovalPlan?
    @State private var done: String?

    var body: some View {
        Group {
            if hasSightings {
                Button(RemoveBirds.button, role: .destructive) {
                    plan = try? SightingStore(context: context).removeSpecies(species.scientific, dryRun: true)
                }
            }
            if let done { Text(done).font(.footnote).foregroundStyle(.secondary) }
        }
        .confirmationDialog(RemoveBirds.title(species.common), isPresented: Binding(get: { plan != nil }, set: { if !$0 { plan = nil } }),
                            titleVisibility: .visible, presenting: plan) { p in
            Button(RemoveBirds.confirm, role: .destructive) { remove(p) }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text(RemoveBirds.lines(p).joined(separator: " "))
        }
    }

    private func remove(_: SightingStore.RemovalPlan) {
        do {
            let removed = try SightingStore(context: context).removeSpecies(species.scientific)
            done = RemoveBirds.done(removed)
            Task { await FriendsModel.shared.sync(context: context) }
        } catch {
            done = "Could not remove it: \(error.localizedDescription)"
        }
    }
}

/// A page whose sighting or recording was removed while it sat under another page (a species page's "Remove from my
/// birds"): going back closes it instead of showing a blank page.
struct GonePage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Text("This was removed.").foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { dismiss() }
    }
}
