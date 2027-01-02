import AuthenticationServices
import SwiftUI

/// Settings › Account (DECISIONS.md #161, redesigned in #248): who you are, friends, the questions you asked, signing in,
/// and leaving. Each thing that is typed has a page of its own.
struct AccountPage: View {
    let account: Account
    var history: AskHistory = .shared
    @State private var ways = Account.Ways(password: true, google: false)
    @State private var confirmSignOut = false
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPage("Account") {
            if let u = account.user {
                Section {
                    VStack(spacing: 6) {
                        Avatar(user: u, size: 76)
                        Text(u.name.isEmpty ? u.email : u.name).font(.title2.bold()).foregroundStyle(palette.text)
                        Text(u.email).font(.subheadline).foregroundStyle(palette.muted)
                        if u.role == "admin" || !account.isApproved {
                            Text(SettingsText.status(u)).font(.subheadline).foregroundStyle(account.isApproved ? palette.muted : palette.warn)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                if account.isApproved {
                    Section { NavigationLink("Friends and sharing") { FriendsView() } }
                    Section("Ask about a bird") {
                        AskConsentToggle(userId: u.id).id(u.id)
                        NavigationLink { PastQuestionsPage(history: history) } label: {
                            LabeledContent("Past questions", value: history.entries.count.formatted())
                        }
                    }
                }
                Section("Your details") {
                    NavigationLink { NamePage(account: account, name: u.name) } label: { LabeledContent("Name", value: u.name) }
                    NavigationLink(ways.password ? "Change password" : "Set a password") { PasswordPage(account: account, ways: ways) }
                }
                if u.role == "admin" && account.isApproved {
                    Section("Admin") { NavigationLink("Manage users") { UserManagementView(account: account) } }
                }
                Section { Button("Sign out") { confirmSignOut = true } }
                if u.role != "admin" {
                    Section {
                        NavigationLink { DeleteAccountView(account: account, ways: ways) } label: { Text("Delete my account").foregroundStyle(palette.error) }
                    }
                }
            } else {
                Section { Text("You’re signed out.").foregroundStyle(palette.muted) }
            }
        }
        .task(id: account.user?.id) {
            history.open(account.user?.id)
            if account.user != nil { ways = await account.signInWays() }
        }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out") {
                Task { await account.signOut(); FriendsModel.shared.signedOut(); history.open(nil); dismiss() }
            }
        } message: { Text("Your birds and recordings stay on this phone.") }
    }
}

/// Everything asked on this phone with its answer, newest first (#248).
struct PastQuestionsPage: View {
    let history: AskHistory
    @State private var confirmClear = false
    @Environment(\.palette) private var palette

    var body: some View {
        SettingsPage("Past questions") {
            if history.entries.isEmpty {
                Section { Text("Nothing here yet. Open a bird you’ve found and tap Ask on its picture.").foregroundStyle(palette.muted) }
            } else {
                Section {
                    ForEach(history.entries.reversed()) { e in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(e.answer.answer).foregroundStyle(palette.text)
                                AnswerSources(answer: e.answer)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.question).foregroundStyle(palette.text)
                                Text("\(e.common) · \(e.askedAt.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(palette.muted)
                            }
                        }
                    }
                } footer: { Text("Kept on this phone only. AI answers can be wrong; check the sources.") }
                Section { Button("Clear past questions", role: .destructive) { confirmClear = true } }
            }
        }
        .confirmationDialog("Clear past questions?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { history.clear() }
        } message: { Text("The questions and answers are deleted from this phone. This can’t be undone.") }
    }
}

/// Where an answer came from, each a link.
struct AnswerSources: View {
    let answer: API.Answer
    @Environment(\.palette) private var palette

    var body: some View {
        let sources = answer.sources?.isEmpty == false ? answer.sources!
            : [.init(name: answer.source.title.isEmpty ? "Wikipedia" : answer.source.title, url: answer.source.url)]
        HStack(spacing: 6) {
            Text("Sources:")
            ForEach(sources, id: \.url) { s in if let u = URL(string: s.url) { Link(destination: u) { Text(s.name).underline().foregroundStyle(palette.accent) } } }
        }
        .font(.caption).foregroundStyle(palette.muted)
        .buttonStyle(.borderless) // each link only on itself, not on the whole row (#233)
    }
}

struct NamePage: View {
    let account: Account
    @State var name: String
    @State private var busy = false
    @State private var error: String?
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPage("Name") {
            Section {
                TextField("Name", text: $name).textContentType(.name).submitLabel(.done).onSubmit { save() }
                    .onChange(of: name) { if name.count > 40 { name = String(name.prefix(40)) } }
            } footer: { Text("Friends see this name, never your email.") }
            if let error { Section { Text(error).foregroundStyle(palette.error) } }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty) }
        }
    }

    private func save() {
        guard !busy, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do { try await account.setName(name); dismiss() } catch { self.error = error.localizedDescription }
        }
    }
}

/// Changing the password; with only Apple or Google (#227), a first one comes by the "Forgot password" link.
struct PasswordPage: View {
    let account: Account
    let ways: Account.Ways
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var busy = false
    @State private var message: String?
    @State private var error: String?
    @Environment(\.palette) private var palette

    var body: some View {
        SettingsPage(ways.password ? "Change password" : "Set a password") {
            if let message {
                Section { Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(palette.ok) }
            } else if ways.password {
                Section { SecureField("Current password", text: $current).textContentType(.password) }
                Section {
                    SecureField("New password", text: $new).textContentType(.newPassword)
                    SecureField("New password again", text: $again).textContentType(.newPassword)
                } footer: {
                    Text(!again.isEmpty && new != again ? "The two new passwords are different." : "At least 8 characters. Your other devices are signed out.")
                }
                Section {
                    Button("Change password") { run("Password changed.") { try await account.changePassword(current: current, new: new) } }
                        .disabled(busy || current.isEmpty || !(8...128).contains(new.count) || new != again)
                }
            } else if let email = account.user?.email {
                Section {
                    Button("Email me a link") { run("A link is on its way to \(email).") { try await account.forgotPassword(email: email) } }.disabled(busy)
                } footer: {
                    Text("You sign in with \(ways.apple == true ? "Apple" : "Google"), so a password is optional. The link opens a page where you choose one.")
                }
            }
            if let error { Section { Text(error).foregroundStyle(palette.error) } }
        }
    }

    private func run(_ done: String, _ work: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do { try await work(); message = done } catch { self.error = error.localizedDescription }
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
            AskHistory.shared.clear() // this account's questions, still open from the Account page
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
            AskHistory.shared.clear() // this account's questions, still open from the Account page
            deleted = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}
