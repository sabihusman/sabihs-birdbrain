import SwiftUI

/// Blocking and reporting a friend or the sender of an invite (DECISIONS.md #230), as the web app's `friends-panel.ts`.
nonisolated enum BlockReport {
    enum Reason: String, CaseIterable, Sendable {
        case name, unwanted, other
        var label: String {
            switch self {
            case .name: "Block and report: offensive name"
            case .unwanted: "Block and report: unwanted contact"
            case .other: "Block and report: something else"
            }
        }
    }

    enum Kind: String, Sendable { case friend, invite }

    static func explain(_ name: String) -> String {
        "\(name) won’t be your friend, and neither of you can invite the other or see the other’s birds. They aren’t told.\n\n"
            + "A report also goes to Sabih, who can close the account. It includes both names and email addresses, and the reason."
    }
}

/// "Block or report" under a friend or an invite: asks which, then does it.
struct BlockButton: View {
    let kind: BlockReport.Kind
    let id: String
    let name: String
    let model: FriendsModel
    @State private var asking = false

    var body: some View {
        Button("Block or report") { asking = true }
            .buttonStyle(.bordered)
            .accessibilityLabel("Block or report \(name)")
            .confirmationDialog("Block \(name)?", isPresented: $asking, titleVisibility: .visible) {
                Button("Block", role: .destructive) { Task { await model.block(kind, id: id, name: name, report: nil) } }
                ForEach(BlockReport.Reason.allCases, id: \.self) { r in
                    Button(r.label, role: .destructive) { Task { await model.block(kind, id: id, name: name, report: r) } }
                }
            } message: {
                Text(BlockReport.explain(name))
            }
    }
}
