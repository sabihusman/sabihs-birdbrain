import Foundation
import Observation

/// The signed-in account (DECISIONS.md #159), as the web app's `ApiClient` keeps it: sign in with email and
/// password, then a 6-digit code when the server asks for one (the admin, or an address never proven); create an
/// account (always with a code; it waits for Sabih's approval); a forgotten password gets a link by email. The session
/// lives in the Keychain; the server's 401 signs the phone out.
@Observable
final class Account {
    #if DEBUG
    static let shared = Account(loadFromKeychain: !ShotDemo.wanted)
    #else
    static let shared = Account()
    #endif

    private(set) var session: API.Session?
    var user: API.User? { session?.user }
    var isApproved: Bool { user?.status == "approved" }

    enum SignIn: Equatable {
        case signedIn
        case needsCode(API.Challenge)
    }

    /// Without the Keychain (tests) nothing is read from it or written to it, so the phone's own sign-in is never touched.
    private let keepsInKeychain: Bool

    init(loadFromKeychain: Bool = true) {
        keepsInKeychain = loadFromKeychain
        session = loadFromKeychain ? SessionKeychain.load() : nil
        #if DEBUG
        if !loadFromKeychain, let user = ShotDemo.user { session = API.Session(token: "", expiresAt: nil, user: user) }
        #endif
    }

    private func set(_ s: API.Session?) {
        session = s
        if keepsInKeychain { SessionKeychain.save(s) }
    }

    func signIn(email: String, password: String) async throws -> SignIn {
        struct Body: Encodable { let email: String; let password: String }
        // A verified member gets a session at once; otherwise a challenge (and the code by email).
        return signedIn(with: try await API.call("/v1/auth/login", body: Body(email: email, password: password), token: nil))
    }

    /// "Continue with Google" (#227): in at once, a new account that waits for approval, or for the admin the emailed code.
    func finishGoogle(_ proof: GoogleSignIn.Proof) async throws -> SignIn {
        signedIn(with: try await API.call("/v1/auth/google/finish", body: proof, token: nil))
    }

    /// "Sign in with Apple" (#232): as with Google.
    func finishApple(_ r: AppleSignIn.Result) async throws -> SignIn {
        struct Body: Encodable { let code: String; let nonce: String; let name: String? }
        return signedIn(with: try await API.call("/v1/auth/apple/finish", body: Body(code: r.proof.code, nonce: r.proof.nonce, name: r.name), token: nil))
    }

    private func signedIn(with reply: LoginReply) -> SignIn {
        switch reply {
        case .session(let s):
            set(s)
            return .signedIn
        case .challenge(let c):
            return .needsCode(c)
        }
    }

    func createAccount(name: String, email: String, password: String) async throws -> API.Challenge {
        struct Body: Encodable { let email: String; let password: String; let name: String? }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await API.call("/v1/auth/signup", body: Body(email: email, password: password, name: trimmed.isEmpty ? nil : trimmed), token: nil)
    }

    func verify(challenge: String, code: String) async throws {
        struct Body: Encodable { let challenge: String; let code: String }
        set(try await API.call("/v1/auth/verify", body: Body(challenge: challenge, code: code), token: nil))
    }

    /// The same answer for every address (the web app's #78): the link opens the web app's reset page.
    func forgotPassword(email: String) async throws {
        struct Body: Encodable { let email: String }
        struct Reply: Decodable { let ok: Bool? }
        let _: Reply = try await API.call("/v1/auth/forgot-password", body: Body(email: email), token: nil)
    }

    /// Re-checks the stored session (status may have changed to approved); a 401 signs out.
    func refresh() async {
        guard let token = session?.token else { return }
        struct Empty: Encodable {}
        do {
            set(try await API.call("/v1/auth/refresh", body: Empty(), token: token))
        } catch let f as API.Failure where f.status == 401 {
            set(nil)
        } catch {
            // offline: keep what we have
        }
    }

    func signOut() async {
        if let token = session?.token {
            struct Empty: Encodable {}
            struct Reply: Decodable {}
            let _: Reply? = try? await API.call("/v1/auth/logout", body: Empty(), token: token)
        }
        set(nil)
    }

    /// The display name friends see (1–40 characters).
    func setName(_ name: String) async throws {
        struct Body: Encodable { let name: String }
        struct Reply: Decodable { let ok: Bool; let user: API.User }
        guard let s = session else { return }
        let r: Reply = try await API.call("/v1/me/name", body: Body(name: name.trimmingCharacters(in: .whitespacesAndNewlines)), token: s.token)
        set(API.Session(token: s.token, expiresAt: s.expiresAt, user: r.user))
    }

    /// Every other session ends; the server hands back a new token for this phone.
    func changePassword(current: String, new: String) async throws {
        struct Body: Encodable { let currentPassword: String; let newPassword: String }
        set(try await API.call("/v1/me/password", body: Body(currentPassword: current, newPassword: new), token: session?.token))
    }

    /// How this account can be opened; a server from before Google sign-in only knows passwords.
    struct Ways: Decodable, Equatable { let password: Bool; let google: Bool; var apple: Bool? = nil }
    func signInWays() async -> Ways {
        (try? await API.call("/v1/me/sign-in", token: session?.token) as Ways) ?? Ways(password: true, google: false)
    }

    /// Deletes an account that has no password: a fresh Google sign-in takes its place.
    func deleteAccount(google: GoogleSignIn.Proof, confirm: String) async throws {
        struct Body: Encodable { let google: GoogleSignIn.Proof; let confirm: String }
        struct Reply: Decodable { let ok: Bool? }
        let _: Reply = try await API.call("/v1/me/delete", body: Body(google: google, confirm: confirm), token: session?.token)
        set(nil)
    }

    /// The same with a fresh Apple sign-in; the server also ends the sign-in at Apple (#232).
    func deleteAccount(apple: AppleSignIn.Proof, confirm: String) async throws {
        struct Body: Encodable { let apple: AppleSignIn.Proof; let confirm: String }
        struct Reply: Decodable { let ok: Bool? }
        let _: Reply = try await API.call("/v1/me/delete", body: Body(apple: apple, confirm: confirm), token: session?.token)
        set(nil)
    }

    /// Deletes the account and everything the server holds for it, at once and for good. `confirm` must be DELETE.
    /// On a refusal (wrong password, wrong word, the admin account) the session stays.
    func deleteAccount(password: String, confirm: String) async throws {
        struct Body: Encodable { let password: String; let confirm: String }
        struct Reply: Decodable { let ok: Bool? }
        let _: Reply = try await API.call("/v1/me/delete", body: Body(password: password, confirm: confirm), token: session?.token)
        set(nil)
    }

    /// "Ask about this bird" (members only): the request is shaped on the phone (`AskRegion.shape`).
    func ask(_ request: AskRegion.Request) async throws -> API.Answer {
        do {
            return try await API.call("/v1/ask", body: request, token: session?.token)
        } catch let f as API.Failure where f.status == 401 {
            set(nil)
            throw f
        }
    }

    /// How many questions are left today; nil when the server can't say (#248).
    func questionsLeft() async -> Int? {
        struct Left: Decodable { let left: Int }
        return (try? await API.call("/v1/ask/left", token: session?.token) as Left)?.left
    }

    /// Has anyone reported this bird to eBird near here lately (#220)? Sends its name and the position rounded to 0.1°.
    func nearbyReports(species: String, latitude: Double, longitude: Double) async throws -> Evidence.Reports {
        struct Body: Encodable { let species: String; let lat: Double; let lon: Double }
        do {
            return try await API.call("/v1/nearby-reports", body: Body(species: species, lat: AskRegion.roundCoordinate(latitude), lon: AskRegion.roundCoordinate(longitude)), token: session?.token)
        } catch let f as API.Failure where f.status == 401 {
            set(nil)
            throw f
        }
    }

    /// The login answer: a session, or a challenge for the emailed code.
    nonisolated enum LoginReply: Decodable {
        case session(API.Session)
        case challenge(API.Challenge)

        init(from decoder: Decoder) throws {
            if let s = try? API.Session(from: decoder) { self = .session(s) } else { self = .challenge(try API.Challenge(from: decoder)) }
        }
    }
}
