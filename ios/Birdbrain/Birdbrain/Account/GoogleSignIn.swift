import AuthenticationServices
import CryptoKit
import SwiftUI

/// "Continue with Google" (DECISIONS.md #227), the web app's `src/api/google.ts`. iOS shows its own sign-in window on our
/// server, which goes on to Google and comes back to `birdbrain://google?code=…`; there is no Google code in the app.
/// The verifier stays here: the code is worth nothing without it.
nonisolated enum GoogleSignIn {
    /// The one-time code and the secret that makes it ours; how the server knows who came back.
    struct Proof: Encodable, Equatable, Sendable { let code: String; let verifier: String }

    static func newVerifier() -> String { base64url(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) }

    static func startURL(verifier: String) -> URL {
        URL(string: "\(API.baseURL.absoluteString)/v1/auth/google/start?app=iphone&challenge=\(base64url(Data(SHA256.hash(data: Data(verifier.utf8)))))")!
    }

    /// What came back: the code, or the server's reason in the app's words.
    static func code(from url: URL) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if url.scheme == "birdbrain", url.host() == "google", let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty { return code }
        throw API.Failure(status: 400, code: items.first { $0.name == "error" }?.value ?? "google_failed")
    }

    /// Opens the window and waits; nil when the person closed it.
    @MainActor static func proof(_ web: WebAuthenticationSession) async throws -> Proof? {
        let verifier = newVerifier()
        do {
            let back = try await web.authenticate(using: startURL(verifier: verifier), callback: .customScheme("birdbrain"), additionalHeaderFields: [:])
            return Proof(code: try code(from: back), verifier: verifier)
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            return nil
        } catch let f as API.Failure {
            if f.code == "google_cancelled" { return nil }
            throw f
        } catch {
            throw API.Failure(status: 0, code: "google_failed")
        }
    }

    /// Which buttons the server offers. An older server, or no connection: none.
    struct Offered: Decodable, Equatable {
        var google = false
        var apple: Bool? = nil
    }
    static func offered() async -> Offered {
        (try? await API.call("/v1/auth/options", token: nil) as Offered) ?? Offered()
    }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Google's button in the colours and one of the wordings Google allows, light and dark.
struct GoogleButton: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let dark = scheme == .dark
        Button(action: action) {
            HStack(spacing: 10) {
                Image("GoogleG").resizable().scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
                Text("Continue with Google").font(.body.weight(.medium))
                    .foregroundStyle(dark ? Color(red: 0.89, green: 0.89, blue: 0.89) : Color(red: 0.12, green: 0.12, blue: 0.12))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(dark ? Color(red: 0.075, green: 0.075, blue: 0.078) : .white, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(dark ? Color(red: 0.557, green: 0.569, blue: 0.561) : Color(red: 0.455, green: 0.467, blue: 0.459)))
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
    }
}
