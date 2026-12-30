import AuthenticationServices
import CryptoKit
import SwiftUI

/// "Sign in with Apple" (DECISIONS.md #232): Apple's own sheet hands back a one-time code, which our server swaps at
/// Apple. The person can hide their address there. The nonce ties Apple's answer to this request.
nonisolated enum AppleSignIn {
    struct Proof: Encodable, Equatable, Sendable { let code: String; let nonce: String }
    struct Result: Equatable, Sendable { let proof: Proof; let name: String? }

    /// What Apple signs: the SHA-256 of the nonce, in hex.
    static func hash(_ nonce: String) -> String { SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined() }

    /// Apple gives the name only the first time, so it goes along with the code.
    static func result(code: Data?, name: PersonNameComponents?, nonce: String) throws -> Result {
        guard let code, let text = String(data: code, encoding: .utf8), !text.isEmpty else { throw API.Failure(status: 0, code: "apple_failed") }
        let full = name.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }?.trimmingCharacters(in: .whitespaces)
        return Result(proof: Proof(code: text, nonce: nonce), name: full?.isEmpty == false ? full : nil)
    }
}

/// Apple's button. `done` gets the proof, or nil when the person closed the sheet.
struct AppleButton: View {
    let done: @MainActor (Swift.Result<AppleSignIn.Result?, Error>) -> Void
    @State private var nonce = ""
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SignInWithAppleButton(.continue) { request in
            nonce = GoogleSignIn.newVerifier() // 32 random bytes
            request.requestedScopes = [.fullName, .email]
            request.nonce = AppleSignIn.hash(nonce)
        } onCompletion: { result in
            done(Swift.Result {
                switch result {
                case .success(let a):
                    let c = a.credential as? ASAuthorizationAppleIDCredential
                    return try AppleSignIn.result(code: c?.authorizationCode, name: c?.fullName, nonce: nonce)
                case .failure(let e as ASAuthorizationError) where e.code == .canceled: return nil
                case .failure: throw API.Failure(status: 0, code: "apple_failed")
                }
            })
        }
        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
        .id(scheme) // the style is fixed when the button is made
        .frame(maxWidth: .infinity, minHeight: 48, maxHeight: 48)
        .clipShape(.rect(cornerRadius: 10))
    }
}
