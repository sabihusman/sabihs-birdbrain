import AuthenticationServices
import SwiftUI

/// My account (DECISIONS.md #161), as the web app's (`src/ui/views/account.ts`, #79): who you are, your display name,
/// your password, friends and sharing, sign out, and deleting the account on its own screen.
struct MyAccountView: View {
    let account: Account
    @State private var editingName = false
    @State private var name = ""
    @State private var changingPassword = false
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var busy = false
    @State private var message: String?
    @State private var error: String?
    @State private var ways = Account.Ways(password: true, google: false)
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Group {
                if let u = account.user {
                    identity(u)
                    nameSection(u)
                    if ways.password { passwordSection } else { setPasswordSection(u) }
                    if account.isApproved {
                        Section { NavigationLink("Friends and sharing") { FriendsView() } }
                    }
                    if let message { Section { Text(message) } }
                    if let error { Section { Text(error).foregroundStyle(palette.error) } }
                    Section {
                        Button("Sign out") {
                            Task { await account.signOut(); FriendsModel.shared.signedOut(); dismiss() }
                        }
                    }
                    deleteSection(u)
                } else {
                    Section { Text("Signed out.").foregroundStyle(palette.muted) }
                }
            }
            .cardRows()
        }
        .themedList()
        .disabled(busy)
        .navigationTitle("My account")
        .navigationBarTitleDisplayMode(.inline)
        .task { ways = await account.signInWays() }
    }

    /// Avatar letter, name, email and the Admin / Member label, with the web app's status line.
    private func identity(_ u: API.User) -> some View {
        Section {
            HStack(spacing: 12) {
                Text(String((u.name.isEmpty ? u.email : u.name).prefix(1)).uppercased())
                    .font(.title2.bold()).foregroundStyle(palette.onAccent)
                    .frame(width: 48, height: 48).background(Circle().fill(palette.accent))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(u.name.isEmpty ? u.email : u.name).font(.headline)
                    Text(u.email).font(.subheadline).foregroundStyle(palette.muted)
                }
                Spacer()
                Text(u.role == "admin" ? "Admin" : "Member").font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(palette.surface2))
            }
            Text(statusText(u)).font(.subheadline).foregroundStyle(palette.muted)
        }
    }

    private func statusText(_ u: API.User) -> String {
        switch u.status {
        case "approved": u.role == "admin" ? "Admin. Member features are enabled." : "Member: ask AI about any bird on its page."
        case "pending": "Waiting for Sabih’s approval. Everything else works meanwhile."
        case "rejected": "This account was not approved."
        default: "This account is disabled."
        }
    }

    @ViewBuilder private func nameSection(_ u: API.User) -> some View {
        Section {
            if editingName {
                TextField("Display name", text: $name).textContentType(.nickname)
                    .onChange(of: name) { if name.count > 40 { name = String(name.prefix(40)) } }
                HStack {
                    Button("Save") { Task { await run("Name saved.") { try await account.setName(name); editingName = false } } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    Button("Cancel") { editingName = false }
                }
            } else {
                Button { name = u.name; editingName = true } label: {
                    LabeledContent("Display name", value: u.name)
                }
                .foregroundStyle(palette.text)
            }
        } footer: {
            Text("What friends see; 1–40 characters. Never your email.")
        }
    }

    /// Someone who only uses Google (#227): a first password comes by the "Forgot password" link.
    private func setPasswordSection(_ u: API.User) -> some View {
        Section {
            Button("Email me a link to set a password") {
                Task { await run("A link is on its way to \(u.email).") { try await account.forgotPassword(email: u.email) } }
            }
        } footer: {
            Text("You sign in with Google. A password is optional.")
        }
    }

    @ViewBuilder private var passwordSection: some View {
        Section {
            if changingPassword {
                SecureField("Current password", text: $current).textContentType(.password)
                SecureField("New password", text: $new).textContentType(.newPassword)
                SecureField("New password again", text: $again).textContentType(.newPassword)
                HStack {
                    Button("Change password") {
                        Task {
                            await run("Password changed. Your other devices are signed out.") {
                                try await account.changePassword(current: current, new: new)
                                changingPassword = false
                                current = ""; new = ""; again = ""
                            }
                        }
                    }
                    .disabled(current.isEmpty || !(8...128).contains(new.count) || new != again)
                    Spacer()
                    Button("Cancel") { changingPassword = false; current = ""; new = ""; again = "" }
                }
            } else {
                Button("Change password") { changingPassword = true }
            }
        } footer: {
            Text("8 to 128 characters. Every other device is signed out.")
        }
    }

    @ViewBuilder private func deleteSection(_ u: API.User) -> some View {
        Section {
            if u.role == "admin" {
                Text("Delete my account: not available for the admin account").foregroundStyle(palette.muted)
            } else {
                NavigationLink { DeleteAccountView(account: account, ways: ways) } label: {
                    Text("Delete my account").foregroundStyle(palette.error)
                }
            }
        }
    }

    private func run(_ success: String, _ work: () async throws -> Void) async {
        busy = true
        error = nil
        message = nil
        defer { busy = false }
        do {
            try await work()
            message = success
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Deleting the account, on its own screen: the password and the word DELETE (the web app's delete screen).
struct DeleteAccountView: View {
    let account: Account
    var ways = Account.Ways(password: true, google: false)
    @Environment(\.webAuthenticationSession) private var web
    @State private var password = ""
    @State private var word = ""
    @State private var busy = false
    @State private var error: String?
    @State private var deleted = false
    @Environment(\.palette) private var palette

    var body: some View {
        List {
            Group {
                if deleted {
                    Section {
                        Text("Your account is deleted.").font(.headline)
                        Text("Your sightings and recordings on this phone are kept, and listening still works without an account.")
                            .foregroundStyle(palette.muted)
                    }
                } else {
                    Section {
                        Text("Deletes your account, friends, invites and shared list at once. No undo. Listening still works without an account.")
                        if ways.password { SecureField("Your password", text: $password).textContentType(.password) }
                        TextField("Type DELETE to confirm", text: $word)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        if !ways.password && ways.apple == true {
                            AppleButton { r in Task { await delete(apple: r) } }
                                .disabled(busy || word.trimmingCharacters(in: .whitespaces) != "DELETE")
                        } else {
                            Button("Delete my account permanently", role: .destructive) { Task { await delete() } }
                                .disabled(busy || (ways.password && password.isEmpty) || word.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } footer: {
                        if !ways.password { Text("You sign in with \(ways.apple == true ? "Apple, so Apple" : "Google, so Google") asks once more that it is you. Then the account is deleted.") }
                    }
                    if let error { Section { Text(error).foregroundStyle(palette.error) } }
                }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Delete my account")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func delete(apple result: Result<AppleSignIn.Result?, Error>) async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            guard let r = try result.get() else { return }
            try await account.deleteAccount(apple: r.proof, confirm: "DELETE")
            FriendsModel.shared.signedOut()
            deleted = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() async {
        let typed = word.trimmingCharacters(in: .whitespaces)
        guard typed == "DELETE" else {
            error = API.Failure(status: 400, code: "confirm_mismatch").localizedDescription
            return
        }
        busy = true
        defer { busy = false }
        do {
            if ways.password {
                try await account.deleteAccount(password: password, confirm: typed)
            } else {
                guard let proof = try await GoogleSignIn.proof(web) else { return }
                try await account.deleteAccount(google: proof, confirm: typed)
            }
            FriendsModel.shared.signedOut()
            deleted = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}
