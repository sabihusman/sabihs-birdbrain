import SwiftData
import SwiftUI

/// Friends and sharing (DECISIONS.md #160), as the web app's My account panel (`friends-panel.ts`,
/// `devices-list.ts`): "Share my species list" with its consent text, invites for you, your friends each with their
/// own "Share with …" switch, add a friend by email, and the devices your list comes from.
struct FriendsView: View {
    @State private var model = FriendsModel.shared
    @State private var email = ""
    @State private var showConsent = false
    @Environment(\.modelContext) private var context
    @Environment(\.palette) private var palette

    var body: some View {
        List {
            Group {
                sharingSection
                if !model.invites.isEmpty { invitesSection }
                friendsSection
                if !model.blocked.isEmpty { blockedSection }
                inviteSection
                devicesSection
                if let m = model.message { Section { Text(m) } }
                if let e = model.error { Section { Text(e).foregroundStyle(palette.error) } }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Friends and sharing")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.sync(context: context)
            await model.load()
        }
        .refreshable { await model.load() }
    }

    private var sharingSection: some View {
        Section {
            SharingSwitch(model: model)
            DisclosureGroup("What friends see", isExpanded: $showConsent) {
                Text(BirdList.consent).font(.footnote)
                Text("Friends’ birds show as “Spotted by” on species pages. Each friend’s switch below controls just them.")
                    .font(.footnote).foregroundStyle(palette.muted)
            }
        } footer: {
            Text("Your bird list (each bird’s name and the day you last saw it, from this phone and your other devices) is kept "
                 + "with your account; this switch decides whether friends see it.")
        }
    }

    private var invitesSection: some View {
        Section("Invites for you") {
            ForEach(model.invites) { inv in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(inv.fromName) invited you to be friends.")
                    HStack {
                        Button("Accept") { Task { await model.respond(inv, accept: true) } }.buttonStyle(.borderedProminent)
                        Button("Decline") { Task { await model.respond(inv, accept: false) } }.buttonStyle(.bordered)
                    }
                    BlockButton(kind: .invite, id: inv.id, name: inv.fromName, model: model)
                }
            }
        }
    }

    private var blockedSection: some View {
        Section("Blocked") {
            ForEach(model.blocked) { p in
                HStack {
                    Text(p.name)
                    Spacer()
                    Button("Unblock") { Task { await model.unblock(p) } }.buttonStyle(.bordered).accessibilityLabel("Unblock \(p.name)")
                }
            }
        }
    }

    private var friendsSection: some View {
        Section {
            if model.friends.isEmpty {
                Text("No friends yet. Invite someone below.").foregroundStyle(palette.muted)
            }
            ForEach(model.friends) { f in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(f.name).font(.headline)
                        Spacer()
                        Text("since \(Date(timeIntervalSince1970: f.since / 1000).formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(palette.muted)
                    }
                    Toggle("Share with \(f.name)", isOn: Binding(get: { f.sharing ?? true },
                                                                 set: { on in Task { await model.setSharing(with: f, on: on) } }))
                        .font(.subheadline)
                        .disabled(!model.sharingOn)
                    HStack {
                        Button("Remove") { Task { await model.remove(f) } }.buttonStyle(.bordered).accessibilityLabel("Remove \(f.name) from your friends")
                        BlockButton(kind: .friend, id: f.id, name: f.name, model: model)
                    }
                }
            }
        } header: {
            Text("Your friends")
        } footer: {
            if !model.friends.isEmpty && !model.sharingOn {
                Text("Turn on “Share my species list” for these switches to matter.")
            }
        }
    }

    private var inviteSection: some View {
        Section {
            TextField("Friend’s email", text: $email)
                .textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Send invite") {
                let address = email.trimmingCharacters(in: .whitespaces)
                Task { await model.invite(email: address); email = "" }
            }
            .disabled(!email.contains("@"))
        } header: {
            Text("Add a friend")
        } footer: {
            // The web app's inviteShareNote and its note under the form.
            Text((model.sharingOn ? "Once you’re friends they see your list; their switch stops it. "
                                  : "Your list isn’t shared. Turn on sharing above for friends to see it. ")
                 + "Members accept on My account. Others get an email, and the invite waits here once they join with that address. "
                 + "Friends see your name, never your email. 10 invites a day, valid 30 days.")
        }
    }

    private var devicesSection: some View {
        Section {
            ForEach(model.birdList?.devices ?? []) { d in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.label + (d.id == FriendsModel.deviceId ? " (this phone)" : ""))
                        Text("\(d.count) bird\(d.count == 1 ? "" : "s")" + (d.syncedAt.map { " · updated \(Date(timeIntervalSince1970: $0 / 1000).formatted(date: .abbreviated, time: .shortened))" } ?? " · earlier uploads"))
                            .font(.caption).foregroundStyle(palette.muted)
                    }
                    Spacer()
                    if d.id != FriendsModel.deviceId {
                        Button("Forget") { Task { await model.forget(d) } }.font(.caption).buttonStyle(.bordered)
                    }
                }
            }
        } header: {
            Text("Your devices")
        } footer: {
            Text("Your bird list combines these. “Forget” takes a device’s birds off the list.")
        }
    }
}
