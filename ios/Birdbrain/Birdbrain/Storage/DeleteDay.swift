import SwiftData
import SwiftUI

/// Deleting a whole day (DECISIONS.md #168), for clearing out a day of testing: a trash button on each day's heading
/// in Sightings and Recordings, then one confirmation naming what will go.
struct DayHeading: View {
    let day: Date
    let onDelete: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        HStack {
            Text(DayHeading.title(day))
            Spacer()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash").font(.subheadline)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(palette.error)
            .accessibilityLabel("Delete everything from \(DayHeading.title(day))")
        }
    }

    nonisolated static func title(_ day: Date) -> String { day.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
}

extension View {
    /// Asks before deleting the day in `day` (set it to show the question), then deletes it.
    func deleteDayConfirmation(day: Binding<Date?>, context: ModelContext) -> some View {
        modifier(DeleteDayConfirmation(day: day, context: context))
    }
}

private struct DeleteDayConfirmation: ViewModifier {
    @Binding var day: Date?
    let context: ModelContext
    @State private var error: String?

    func body(content: Content) -> some View {
        let store = SightingStore(context: context)
        let contents = day.flatMap { try? store.contents(of: $0) } ?? .init()
        content
            .confirmationDialog("Delete everything from \(day.map(DayHeading.title) ?? "this day")?",
                                isPresented: Binding(get: { day != nil }, set: { if !$0 { day = nil } }),
                                titleVisibility: .visible, presenting: day) { d in
                Button("Delete this day", role: .destructive) {
                    do { try store.deleteDay(d) } catch { self.error = "That day could not be deleted: \(error.localizedDescription)" }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(Self.summary(contents) + " This can’t be undone.")
            }
            .alert("Not deleted", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
    }

    static func summary(_ c: SightingStore.DayContents) -> String {
        let s = "\(c.sightings) sighting\(c.sightings == 1 ? "" : "s")"
        let r = "\(c.recordings) recording\(c.recordings == 1 ? "" : "s")"
        return "\(s) and \(r) will be deleted from this phone."
    }
}
