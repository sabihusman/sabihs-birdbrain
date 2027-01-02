import AuthenticationServices
import SwiftUI

/// Signing in and making an account (DECISIONS.md #159, redesigned in #248), one thing per page: why an account and the
/// ways in, then the email, then the emailed code. Apple and Google come first because they need no password.
struct SignInSheet: View {
    enum Mode { case signIn, create }
    enum Step: Equatable { case start, email, forgot, linkSent, code(API.Challenge), done }

    let account: Account
    @State private var mode: Mode
    @State private var step: Step
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var showsPassword = false
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    /// A new code can be asked for after this.
    @State private var resendAt = Date.now
    /// "Continue with Google" (#227) and "Sign in with Apple" (#232), when the server offers them; nil while it is asked.
    @State private var offered: GoogleSignIn.Offered?
    @FocusState private var focus: Field?
    @Environment(\.webAuthenticationSession) private var web
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    private enum Field { case name, email, password, code }

    init(account: Account, mode: Mode = .signIn, step: Step = .start) {
        self.account = account
        _mode = State(initialValue: mode)
        _step = State(initialValue: step)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.s3) {
                switch step {
                case .start: start
                case .email: emailPage
                case .forgot: forgotPage
                case .linkSent: linkSentPage
                case .code(let c): codePage(c)
                case .done: donePage
                }
            }
            .disabled(busy) // the Close button stays
            .padding(.horizontal, Metrics.s4)
            .padding(.bottom, Metrics.s4)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { bar }
        .background(palette.page.ignoresSafeArea())
        .interactiveDismissDisabled(busy || isCode) // not lost by a slip while fetching the code from Mail
        .task {
            #if DEBUG
            if ShotDemo.wanted { offered = .init(google: true, apple: true) } // a picture asks no server
            #endif
            if offered == nil { offered = await GoogleSignIn.offered() }
        }
    }

    private var isCode: Bool { if case .code = step { true } else { false } }

    // MARK: The pages

    private var bar: some View {
        HStack {
            if step != .start && step != .done {
                Button { go(step == .email || isCode ? .start : .email) } label: {
                    Image(systemName: "chevron.left").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back")
            }
            Spacer()
            Button { dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44) }
                .accessibilityLabel("Close")
        }
        .foregroundStyle(palette.muted)
        .padding(.horizontal, Metrics.s2)
        .background(palette.page)
    }

    @ViewBuilder private var start: some View {
        BirdsOnABranch().frame(height: 170).clipShape(.rect(cornerRadius: Metrics.cardRadius))
        title(mode == .create ? "Make Birdbrain yours" : "Welcome to Birdbrain",
              "An account is free and optional. Listening works without one.")
        VStack(alignment: .leading, spacing: 12) {
            benefit("bubble.left.and.text.bubble.right", "Ask about the birds you’ve found")
            benefit("person.2", "Share your bird list with friends")
            benefit("iphone.gen3", "Keep one bird list on all your devices")
        }
        .padding(.bottom, Metrics.s2)
        VStack(spacing: 10) {
            if let offered {
                if offered.apple == true { AppleButton { r in Task { await withApple(r) } } }
                if offered.google { GoogleButton { Task { await withGoogle() } } }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 106)
            }
            Button { go(.email) } label: { Label("Continue with email", systemImage: "envelope").font(.body.weight(.medium)) }
                .buttonStyle(SecondaryButtonStyle())
        }
        errorLine
        VStack(spacing: 6) {
            Text("Your recordings stay on this phone.")
            Link("Privacy policy", destination: PublicPages.privacy)
        }
        .font(.footnote).foregroundStyle(palette.muted).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var emailPage: some View {
        title(mode == .create ? "Create your account" : "Sign in with email",
              mode == .create ? "We’ll email you a code to confirm the address." : nil)
        if mode == .create {
            field("Name", .name, note: "Friends see this. You can leave it empty.") {
                TextField("Name", text: $name, prompt: Text("")).textContentType(.name).submitLabel(.next).onSubmit { focus = .email }
            }
        }
        emailField(.next) { focus = .password }
        field("Password", .password, note: mode == .create ? "At least 8 characters." : nil,
              met: mode == .create && (8...128).contains(password.count)) {
            HStack {
                Group {
                    if showsPassword { TextField("Password", text: $password, prompt: Text("")) } else { SecureField("Password", text: $password, prompt: Text("")) }
                }
                .textContentType(mode == .create ? .newPassword : .password)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go).onSubmit { if canSubmit { Task { await submit() } } }
                Button(showsPassword ? "Hide" : "Show") { showsPassword.toggle(); focus = .password }
                    .font(.subheadline.weight(.semibold)).accessibilityLabel(showsPassword ? "Hide password" : "Show password")
            }
        }
        if mode == .signIn {
            Button("Forgot your password?") { go(.forgot) }.font(.subheadline).frame(minHeight: 32)
        }
        errorLine
        primary(mode == .create ? "Create account" : "Sign in", enabled: canSubmit) { await submit() }
        Button { withAnimation { mode = mode == .create ? .signIn : .create; error = nil } } label: {
            Text(mode == .create ? "Already have an account? **Sign in**" : "New here? **Create an account**")
        }
        .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
    }

    @ViewBuilder private var forgotPage: some View {
        title("Forgot your password?", "We’ll email you a link to choose a new one.")
        emailField(.go) { if okEmail { Task { await sendLink() } } }
        errorLine
        primary("Send the link", enabled: okEmail) { await sendLink() }
    }

    @ViewBuilder private var linkSentPage: some View {
        letter
        title("Check your email", "If \(address) has an account, a link is on its way. It opens a page where you choose a new password. Then come back and sign in.")
        primary("Back to sign in") { go(.email) }
    }

    @ViewBuilder private func codePage(_ c: API.Challenge) -> some View {
        letter
        title("Check your email", "We sent a 6-digit code to \(c.email ?? address). It works for \(max(1, c.expiresInSeconds / 60)) minutes.")
        CodeBoxes(code: $code).focused($focus, equals: .code)
            .onChange(of: code) { if code.count == 6 && !busy { Task { await confirm(c) } } }
            .onAppear { focus = .code }
        errorLine
        if busy { ProgressView().frame(maxWidth: .infinity) }
        // Only with the password at hand: signing in again sends a fresh code.
        if !password.isEmpty {
            TimelineView(.periodic(from: .now, by: 1)) { t in
                let wait = Int(resendAt.timeIntervalSince(t.date).rounded(.up))
                Button(wait > 0 ? "Send a new code in \(wait) s" : "Send a new code") { Task { await resend() } }
                    .font(.subheadline).disabled(wait > 0).frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        Text("Nothing there? Look in your junk mail.").font(.footnote).foregroundStyle(palette.muted).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var donePage: some View {
        BirdsOnABranch().frame(height: 200).clipShape(.rect(cornerRadius: Metrics.cardRadius))
        let first = account.user?.name.split(separator: " ").first.map(String.init) ?? ""
        title(first.isEmpty || first.contains("@") ? "You’re in" : "You’re in, \(first)",
              account.isApproved ? "Your account is ready." : "Waiting for approval. Everything else works meanwhile.")
        if account.isApproved {
            VStack(alignment: .leading, spacing: 12) {
                benefit("bubble.left.and.text.bubble.right", "To ask: open a bird you’ve found and tap Ask on its picture")
                benefit("person.2", "To add friends: Settings › Account › Friends and sharing")
            }
        }
        primary("Done") { dismiss() }.padding(.top, Metrics.s2)
    }

    // MARK: Parts

    private var letter: some View {
        Image(systemName: "envelope.open").font(.system(size: 40, weight: .light)).foregroundStyle(palette.accent)
            .frame(width: 88, height: 88).background(Circle().fill(palette.surface2)).padding(.top, Metrics.s2).accessibilityHidden(true)
    }

    private func title(_ text: String, _ under: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.title.bold()).foregroundStyle(palette.text).accessibilityAddTraits(.isHeader)
            if let under { Text(under).foregroundStyle(palette.muted) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func benefit(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).foregroundStyle(palette.accent).frame(width: 26).accessibilityHidden(true)
            Text(text).foregroundStyle(palette.text)
        }
    }

    private func field(_ label: String, _ which: Field, note: String? = nil, met: Bool = false, @ViewBuilder input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(palette.text).accessibilityHidden(true)
            input()
                .focused($focus, equals: which)
                .foregroundStyle(palette.text)
                .padding(.horizontal, 14).frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).strokeBorder(focus == which ? palette.accent : palette.line, lineWidth: focus == which ? 2 : 1))
            if let note {
                Label(note, systemImage: met ? "checkmark.circle.fill" : "circle").labelStyle(NoteLabel(showsIcon: which == .password))
                    .font(.footnote).foregroundStyle(met ? palette.ok : palette.muted)
            }
        }
    }

    private func emailField(_ key: SubmitLabel, then: @escaping () -> Void) -> some View {
        field("Email", .email) {
            TextField("Email", text: $email, prompt: Text(""))
                .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(key).onSubmit(then)
        }
    }

    @ViewBuilder private var errorLine: some View {
        if let error { Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(palette.error) }
    }

    private func primary(_ text: String, enabled: Bool = true, _ work: @escaping () async -> Void) -> some View {
        Button { Task { await work() } } label: { if busy { ProgressView().tint(palette.onAccent) } else { Text(text) } }
            .buttonStyle(PrimaryButtonStyle()).disabled(!enabled)
    }

    // MARK: What happens

    private var address: String { email.trimmingCharacters(in: .whitespaces) }
    private var okEmail: Bool { address.contains("@") && address.count >= 3 }
    private var canSubmit: Bool { okEmail && (mode == .create ? (8...128).contains(password.count) : !password.isEmpty) }

    private func go(_ next: Step) {
        focus = nil
        error = nil
        code = ""
        withAnimation(.easeInOut(duration: 0.25)) { step = next }
    }

    private func run(_ work: () async throws -> Void) async {
        busy = true
        error = nil
        defer { busy = false }
        do { try await work() } catch {
            self.error = error.localizedDescription
            code = ""
        }
    }

    private func finish(_ r: Account.SignIn) {
        switch r {
        case .signedIn: dismiss()
        case .needsCode(let c): askForCode(c)
        }
    }

    private func askForCode(_ c: API.Challenge) {
        resendAt = .now.addingTimeInterval(30)
        go(.code(c))
    }

    private func withApple(_ result: Result<AppleSignIn.Result?, Error>) async {
        await run { if let r = try result.get() { finish(try await account.finishApple(r)) } } // nil: closed the sheet
    }

    private func withGoogle() async {
        await run { if let proof = try await GoogleSignIn.proof(web) { finish(try await account.finishGoogle(proof)) } }
    }

    private func submit() async {
        await run {
            if mode == .create { askForCode(try await account.createAccount(name: name, email: address, password: password)) }
            else { finish(try await account.signIn(email: address, password: password)) }
        }
    }

    private func sendLink() async {
        await run { try await account.forgotPassword(email: address); go(.linkSent) }
    }

    private func resend() async {
        await run { finish(try await account.signIn(email: address, password: password)) }
    }

    private func confirm(_ c: API.Challenge) async {
        await run {
            try await account.verify(challenge: c.challenge, code: code)
            if mode == .create { go(.done) } else { dismiss() }
        }
        if error != nil { focus = .code }
    }
}

private struct NoteLabel: LabelStyle {
    let showsIcon: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { if showsIcon { configuration.icon.accessibilityHidden(true) }; configuration.title }
    }
}

/// The emailed code, a box per digit. One text field lies over them, so typing, pasting and iOS's own suggestion all work.
struct CodeBoxes: View {
    @Binding var code: String
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<6, id: \.self) { i in
                let digits = Array(code)
                Text(i < digits.count ? String(digits[i]) : " ")
                    .font(.title.weight(.semibold)).monospacedDigit().foregroundStyle(palette.text)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(RoundedRectangle(cornerRadius: 12).fill(palette.card))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(i == digits.count ? palette.accent : palette.line, lineWidth: i == digits.count ? 2 : 1))
            }
        }
        .accessibilityHidden(true)
        .overlay {
            TextField("6-digit code", text: $code, prompt: Text(""))
                .textContentType(.oneTimeCode).keyboardType(.numberPad)
                .foregroundStyle(.clear).tint(.clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
                .onChange(of: code) {
                    let clean = String(code.filter { $0.isASCII && $0.isNumber }.prefix(6))
                    if clean != code { code = clean }
                }
        }
    }
}

/// Three birds from the tree on a branch at daybreak, or at dusk in the dark theme.
struct BirdsOnABranch: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var landed = false

    private static let birds: [(sci: String, x: CGFloat, size: CGFloat, left: Bool)] = [
        ("Poecile atricapillus", 0.24, 0.40, false), ("Cardinalis cardinalis", 0.52, 0.52, false), ("Cyanocitta cristata", 0.79, 0.50, true),
    ]

    var body: some View {
        let dark = palette == .dark
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            // The branch is one curve; the birds stand on it.
            let from = CGPoint(x: -10, y: h * 0.86), bend = CGPoint(x: w / 2, y: h * 0.74), to = CGPoint(x: w + 10, y: h * 0.80)
            ZStack {
                LinearGradient(colors: dark ? [Color(hex: 0x14252B), Color(hex: 0x2C4A4A), Color(hex: 0xA8664A)]
                                            : [Color(hex: 0xBFD9D6), Color(hex: 0xF3E3BF), Color(hex: 0xF3BE86)], startPoint: .top, endPoint: .bottom)
                Circle().fill(Color(hex: dark ? 0xF8EAD0 : 0xFFF3D6)).frame(width: h * 0.26).position(x: w * 0.86, y: h * 0.24).opacity(dark ? 0.9 : 1)
                Canvas { ctx, _ in
                    let bark = Color(hex: dark ? 0x1E1714 : 0x5B4332), leaf = Color(hex: dark ? 0x3F6B52 : 0x5C8A5E)
                    var path = Path()
                    path.move(to: from)
                    path.addQuadCurve(to: to, control: bend)
                    ctx.stroke(path, with: .color(bark), style: .init(lineWidth: 9, lineCap: .round))
                    for (x, up) in [(0.07, true), (0.13, false), (0.385, false), (0.655, true), (0.93, true), (0.97, false)] {
                        let p = Self.point(x, from, bend, to)
                        var one = ctx
                        one.translateBy(x: p.x, y: p.y + (up ? -9 : 9))
                        one.rotate(by: .degrees(up ? -38 : 35))
                        one.fill(Path(ellipseIn: CGRect(x: -11, y: -5, width: 22, height: 10)), with: .color(leaf))
                    }
                }
                ForEach(Array(Self.birds.enumerated()), id: \.offset) { i, b in
                    let size = h * b.size, p = Self.point(b.x, from, bend, to)
                    BirdArt(shape: .songbird, plumage: Plumage.of(b.sci), width: size)
                        .scaleEffect(x: b.left ? -1 : 1)
                        .position(x: p.x, y: p.y - 3 - size * (BirdArt.feet + 12 - BirdArt.box.height / 2) / BirdArt.box.width)
                        .offset(y: landed || still ? 0 : -h)
                        .animation(.spring(duration: 0.7, bounce: 0.25).delay(0.12 * Double(i)), value: landed)
                }
            }
        }
        .onAppear { landed = true }
        .accessibilityElement()
        .accessibilityLabel("A chickadee, a cardinal and a blue jay on a branch")
    }

    private static func point(_ x: Double, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGPoint {
        let u = 1 - x
        return CGPoint(x: u * u * a.x + 2 * u * x * b.x + x * x * c.x, y: u * u * a.y + 2 * u * x * b.y + x * x * c.y)
    }
}
