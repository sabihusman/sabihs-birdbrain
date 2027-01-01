import SwiftUI

/// Species, signed out only: why an account helps, with the two ways in (the web app's `share-banner.ts`, #128, #205).
/// × hides it on this phone for good; members and people waiting for approval never see it.
nonisolated enum ShareBanner {
    static let key = "birdbrain.sharebanner.v1"
    static let closed = "closed"
    static let title = "Share your birds with friends"
    static let text = "Friends see which birds you’ve spotted, and you see theirs."
    static let create = "Create free account"
    static let signIn = "Sign in"

    /// `shareBannerWanted`.
    static func wanted(signedIn: Bool, stored: String) -> Bool { !signedIn && stored != closed }
}

struct ShareBannerCard: View {
    let open: (SignInSheet.Mode) -> Void
    let close: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("👥").font(.title2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(ShareBanner.title).font(.headline).foregroundStyle(palette.text).accessibilityAddTraits(.isHeader)
                Text(ShareBanner.text).font(.subheadline).foregroundStyle(palette.muted)
                // Side by side, or one above the other when the text is large.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { actions }
                    VStack(alignment: .leading, spacing: 4) { actions }
                }
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(palette.muted)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
            .padding(.top, -10).padding(.trailing, -12)
        }
        // Each button takes its own taps in a list row.
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var actions: some View {
        Button { open(.create) } label: {
            Text(ShareBanner.create).font(.subheadline.weight(.semibold)).foregroundStyle(palette.onAccent).fixedSize()
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(palette.accent))
        }
        Button { open(.signIn) } label: {
            Text(ShareBanner.signIn).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent).fixedSize()
                .frame(minHeight: 44).contentShape(Rectangle())
        }
    }
}

/// "Share my species list": the account's one switch with its status line, on Species (#205) and on Friends and sharing
/// (the web app's `sharingRow`). It can only be used once the account's choice is known, and keeps still while saving.
struct SharingSwitch: View {
    let model: FriendsModel
    /// Says here why the last change failed; the Friends page has its own error line.
    var showsProblem = false
    @State private var saving: Bool?
    @State private var problem: String?
    @Environment(\.palette) private var palette

    /// `shareStatusText`; nil while the account's choice has not arrived.
    nonisolated static func status(_ on: Bool?) -> String {
        guard let on else { return "Checking whether sharing is on…" }
        return on ? "Sharing is on. Updated after each sighting, from all your devices." : "Sharing is off. Friends don’t see your list. Birdbrain keeps a copy for your account."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Share my species list", isOn: Binding(get: { saving ?? model.sharingOn }, set: set))
                .disabled(model.birdList == nil || saving != nil)
            Text(Self.status(model.birdList.map { _ in model.sharingOn })).font(.footnote).foregroundStyle(palette.muted)
            if showsProblem, let problem { Text(problem).font(.footnote).foregroundStyle(palette.error) }
        }
    }

    private func set(_ on: Bool) {
        guard saving == nil else { return }
        saving = on
        Task {
            problem = await model.setAccountSharing(on)
            saving = nil // the switch shows what the server answered: back where it was after a failure
        }
    }
}
