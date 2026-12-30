import AuthenticationServices
import SwiftUI

/// Sign in, create an account, the emailed code and a forgotten password (DECISIONS.md #159), with the web app's
/// words (`src/ui/views/auth.ts`, `describeApiError`).
struct SignInSheet: View {
    enum Mode { case signIn, create, forgot }

    let account: Account
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var mode: Mode

    init(account: Account, mode: Mode = .signIn) {
        self.account = account
        _mode = State(initialValue: mode)
    }
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var again = ""
    @State private var code = ""
    @State private var challenge: API.Challenge?
    @State private var busy = false
    @State private var message: String?
    @State private var error: String?
    /// The server offers "Continue with Google" (#227).
    @State private var google = false
    @Environment(\.webAuthenticationSession) private var web

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let challenge { codeSection(challenge) } else { formSection }
                    if let error { Section { Text(error).foregroundStyle(palette.error) } }
                    if let message { Section { Text(message).foregroundStyle(palette.text) } }
                }
                .cardRows()
            }
            .themedList()
            .navigationTitle(challenge != nil ? "Check your email" : mode == .create ? "Create an account" : mode == .forgot ? "Forgot password" : "Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .disabled(busy)
            .task { google = await GoogleSignIn.isOffered() }
        }
    }

    private func continueWithGoogle() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            guard let proof = try await GoogleSignIn.proof(web) else { return } // closed the window
            switch try await account.finishGoogle(proof) {
            case .signedIn: dismiss()
            case .needsCode(let c): challenge = c
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    @ViewBuilder private var formSection: some View {
        Section {
            if mode == .create {
                TextField("Name (shown to friends; optional)", text: $name).textContentType(.name)
            }
            TextField("Email", text: $email)
                .textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            if mode != .forgot {
                SecureField("Password", text: $password).textContentType(mode == .create ? .newPassword : .password)
            }
            if mode == .create {
                SecureField("Password again", text: $again).textContentType(.newPassword)
            }
            Button(mode == .create ? "Create account" : mode == .forgot ? "Send me a reset link" : "Sign in") { Task { await submit() } }
                .disabled(!canSubmit)
        } footer: {
            switch mode {
            case .signIn: Text("Same account as the web app. Members can ask about birds; your sightings stay on this phone.")
            case .create: Text("At least 8 characters. We email you a code to confirm the address; then Sabih approves new accounts.")
            case .forgot: Text("If the address has an account, a link to set a new password arrives by email. It opens the web app.")
            }
        }
        if google && mode != .forgot {
            Section {
                GoogleButton { Task { await continueWithGoogle() } }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            } header: {
                Text("Or")
            } footer: {
                Text("No password needed. Google learns that you use Birdbrain, nothing about your birds. A new account still waits for Sabih’s approval.")
            }
        }
        Section {
            if mode != .signIn { Button("I have an account: sign in") { switchTo(.signIn) } }
            if mode != .create { Button("Create an account") { switchTo(.create) } }
            if mode != .forgot { Button("Forgot your password?") { switchTo(.forgot) } }
        }
    }

    private func codeSection(_ c: API.Challenge) -> some View {
        Section {
            TextField("6-digit code", text: $code)
                .textContentType(.oneTimeCode).keyboardType(.numberPad)
                .onChange(of: code) { code = String(code.filter(\.isNumber).prefix(6)) }
            Button("Confirm") { Task { await confirm(c) } }.disabled(code.count != 6)
        } footer: {
            Text("We sent a code to \(c.email ?? email). It expires in \(max(1, c.expiresInSeconds / 60)) minutes.")
        }
    }

    private var canSubmit: Bool {
        let okEmail = email.contains("@") && email.count >= 3
        switch mode {
        case .signIn: return okEmail && !password.isEmpty
        case .create: return okEmail && (8...128).contains(password.count) && password == again
        case .forgot: return okEmail
        }
    }

    private func switchTo(_ m: Mode) {
        mode = m
        error = nil
        message = nil
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        let address = email.trimmingCharacters(in: .whitespaces)
        do {
            switch mode {
            case .signIn:
                switch try await account.signIn(email: address, password: password) {
                case .signedIn: dismiss()
                case .needsCode(let c): challenge = c
                }
            case .create:
                challenge = try await account.createAccount(name: name, email: address, password: password)
            case .forgot:
                try await account.forgotPassword(email: address)
                message = "If \(address) has an account, a link is on its way."
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func confirm(_ c: API.Challenge) async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await account.verify(challenge: c.challenge, code: code)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The account in Settings: who is signed in and their status, or the way in.
struct AccountSection: View {
    let account: Account
    /// The page shows the sign-in sheet (a sheet inside a list row closes itself when the row redraws).
    @Binding var signingIn: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        Section {
            if let user = account.user {
                LabeledContent("Signed in as", value: user.name)
                LabeledContent("Email", value: user.email)
                LabeledContent("Account", value: statusText(user))
                if user.status == "pending" {
                    Text("Waiting for approval: member features unlock once Sabih approves your account.")
                        .font(.footnote).foregroundStyle(palette.muted)
                }
                NavigationLink("My account") { MyAccountView(account: account) }
                if user.role == "admin" && account.isApproved {
                    NavigationLink("Manage users") { UserManagementView(account: account) }
                }
                if account.isApproved {
                    NavigationLink("Friends and sharing") { FriendsView() }
                }
            } else {
                Button("Sign in or create an account") { signingIn = true }
            }
        } header: {
            Text("Account")
        } footer: {
            Text("Signing in is optional. Listening, sightings and the map work without an account and stay on this phone.")
        }
        .task { await account.refresh() }
    }

    private func statusText(_ u: API.User) -> String {
        switch u.status {
        case "approved": u.role == "admin" ? "Admin" : "Member"
        case "pending": "Waiting for approval"
        case "rejected": "Not approved"
        default: "Disabled"
        }
    }
}

/// "Ask about this bird" on a species page (members only; `ask-box.ts`): the question, what will be sent, the
/// answer with its cited sections and sources.
struct AskBox: View {
    let species: Species
    let account: Account
    /// The page shows the sign-in sheet.
    @Binding var signingIn: Bool
    @State private var question = ""
    @State private var busy = false
    @State private var answer: API.Answer?
    @State private var error: String?
    @Environment(\.palette) private var palette

    private static let maxQuestion = 500

    var body: some View {
        Section("Ask about this bird") {
            if account.user == nil {
                Text("Sign in to ask an AI about this bird (answers use only Wikipedia, NatureServe and eBird).")
                    .font(.subheadline).foregroundStyle(palette.muted)
                Button("Sign in or create an account") { signingIn = true }
            } else if !account.isApproved {
                Text(account.user?.status == "pending" ? "Questions unlock once Sabih approves your account."
                                                       : "Your account cannot use member features.")
                    .font(.subheadline).foregroundStyle(palette.muted)
            } else {
                TextField("Ask about the \(species.common)", text: $question, axis: .vertical)
                    .lineLimit(2...5)
                    .onChange(of: question) { if question.count > Self.maxQuestion { question = String(question.prefix(Self.maxQuestion)) } }
                HStack {
                    Text("\(question.count)/\(Self.maxQuestion)").font(.caption).foregroundStyle(palette.muted).monospacedDigit()
                    Spacer()
                    Button(busy ? "Thinking…" : "Ask") { Task { await send() } }
                        .disabled(busy || question.trimmingCharacters(in: .whitespaces).count < 3)
                }
                if let error { Text(error).foregroundStyle(palette.error) }
                if let a = answer { answerView(a) }
                Text("AI answers can be wrong. Sources: Wikipedia (biology), NatureServe (conservation status), eBird (sightings, last 30 days). Each fact names its source; check the links.")
                    .font(.caption).foregroundStyle(palette.muted)
                Text(sentNote).font(.caption).foregroundStyle(palette.muted)
            }
        }
    }

    @ViewBuilder private func answerView(_ a: API.Answer) -> some View {
        Text(a.answer)
        if let cites = a.citations, !cites.isEmpty {
            HStack(spacing: 4) {
                Text("Sections cited:")
                ForEach(cites, id: \.url) { c in if let u = URL(string: c.url) { Link(c.section, destination: u) } }
            }
            .font(.caption)
        }
        let sources = a.sources?.isEmpty == false ? a.sources! : [.init(name: a.source.title.isEmpty ? "Wikipedia" : a.source.title, url: a.source.url)]
        HStack(spacing: 4) {
            Text("Sources:")
            ForEach(sources, id: \.url) { s in if let u = URL(string: s.url) { Link(s.name, destination: u) } }
            if a.context == "summary" { Text("(Wikipedia summary only)") }
        }
        .font(.caption)
    }

    private var position: (Double, Double)? {
        LocationService.shared.location.map { ($0.coordinate.latitude, $0.coordinate.longitude) }
    }

    /// The web app's line saying exactly what goes to the server.
    private var sentNote: String { Self.sentNote(question: question, position: position) }

    static func sentNote(question: String, position: (Double, Double)?) -> String {
        let region = position.map { AskRegion.region(latitude: $0.0, longitude: $0.1) } ?? "none"
        let nearby = position != nil && AskRegion.isNearbyQuestion(question)
        return "Sends: species, question, region \(AskRegion.describe(region))\(position == nil ? " (location off)" : "")"
            + (nearby ? " and your position to ~10 km. Nothing else." : ". “Near me” questions add your position (~10 km) when location is on.")
    }

    private func send() async {
        busy = true
        error = nil
        defer { busy = false }
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            answer = try await account.ask(AskRegion.shape(species: species.scientific, question: q,
                                                            latitude: position?.0, longitude: position?.1))
        } catch {
            self.error = error.localizedDescription
        }
    }
}
