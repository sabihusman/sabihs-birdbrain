import Foundation

/// The one line on Listen that says what the location filter is doing: the web app's `locationBanner` and
/// `notUsualToggleText` (`src/species/sound-only.ts`, DECISIONS.md #93, #103, #150), same words.
nonisolated struct LocationBanner: Equatable {
    enum Kind: Equatable { case filter, held, locating, none }

    let kind: Kind
    let text: String
    /// "2 · show" / "2 · hide" when birds are held back.
    let count: String?

    init(hasLocation: Bool, locating: Bool, heldBack: Int, open: Bool) {
        if hasLocation {
            if heldBack > 0 {
                self.init(kind: .held, text: "Not usual here:", count: "\(heldBack) · \(open ? "hide" : "show")")
            } else {
                self.init(kind: .filter, text: "Birds not usual here are held back", count: nil)
            }
        } else if locating {
            self.init(kind: .locating, text: "Finding your location…", count: nil)
        } else {
            self.init(kind: .none, text: "No location: every species can show", count: nil)
        }
    }

    private init(kind: Kind, text: String, count: String?) {
        self.kind = kind
        self.text = text
        self.count = count
    }

    /// "2 birds not usual here": the row that opens their list (#224).
    static func heldText(_ count: Int) -> String { "\(count) bird\(count == 1 ? "" : "s") not usual here" }
}
