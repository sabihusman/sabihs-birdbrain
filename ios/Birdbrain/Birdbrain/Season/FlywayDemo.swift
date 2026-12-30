#if DEBUG
import SwiftUI

/// Debug builds only, `-birdbrain.debugFlyway YES`: the migration map as "Bird calendar" opens it, so its search can be looked at
/// on a phone (#222): `-birdbrain.debugFlywaySearch "bank sw"` opens the sheet with that typed,
/// `-birdbrain.debugFlywayBird "bank swallow"` shows the first bird found.
struct FlywayDemo: View {
    static var wanted: Bool { UserDefaults.standard.bool(forKey: "birdbrain.debugFlyway") }
    @State private var bird: Species?
    @State private var open = UserDefaults.standard.string(forKey: "birdbrain.debugFlywaySearch") != nil

    var body: some View {
        NavigationStack { FlywayPage(bird: bird) }
            .sheet(isPresented: $open) {
                FlywaySearchSheet(model: .shared, query: UserDefaults.standard.string(forKey: "birdbrain.debugFlywaySearch") ?? "") { bird = $0 }
            }
            .task {
                guard let name = UserDefaults.standard.string(forKey: "birdbrain.debugFlywayBird") else { return }
                await FlywayModel.shared.prepareSearch()
                bird = FlywayModel.shared.search?.find(name, near: []).elsewhere.first?.species
            }
    }
}
#endif
