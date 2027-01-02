import Foundation
import Security

/// The Birdbrain server, as the web app's `ApiClient` uses it (`src/api/client.ts`; DECISIONS.md #159): JSON over
/// HTTPS to `https://bird-brain.duckdns.org`, a bearer token after sign-in. The server needs no change for the app:
/// its CORS rules only concern browsers, and sign-in calls Better Auth from inside the server.
nonisolated enum API {
    static let baseURL = URL(string: "https://bird-brain.duckdns.org")!

    struct User: Codable, Equatable, Sendable {
        let id: String
        let email: String
        let name: String
        /// "pending", "approved", "rejected" or "disabled".
        let status: String
        /// "member" or "admin".
        let role: String
    }

    struct Session: Codable, Equatable, Sendable {
        let token: String
        let expiresAt: String?
        let user: User
    }

    struct Challenge: Decodable, Equatable, Sendable {
        let challenge: String
        let expiresInSeconds: Int
        /// Where the code went; after Google nobody typed an address.
        var email: String? = nil
    }

    struct Answer: Codable, Sendable {
        struct Source: Codable, Sendable { let name: String; let url: String }
        struct Citation: Codable, Sendable { let section: String; let url: String }
        struct Page: Codable, Sendable { let title: String; let url: String }
        let answer: String
        let source: Page
        let citations: [Citation]?
        let context: String?
        let sources: [Source]?
        /// Questions left today (#229); absent from older servers.
        var left: Int? = nil
    }

    struct Failure: LocalizedError, Equatable {
        let status: Int
        let code: String

        /// The web app's words for each error (`describeApiError`).
        var errorDescription: String? {
            switch code {
            case "network": "Could not reach the server. Check your connection."
            case "invalid_credentials": "Email or password is wrong."
            case "invalid_code": "That code is wrong or has expired. Sign in again to get a new one."
            case "rate_limited": "Too many attempts. Wait a few minutes and try again."
            case "email_unavailable": "Couldn’t send your code. Try again in a minute."
            case "account_disabled": "This account is disabled."
            case "not_approved": "Your account is awaiting approval."
            case "user_cap": "You’ve reached today’s limit of questions. Try again tomorrow."
            case "not_your_bird": "You can ask only about birds you’ve found."
            case "report_not_sent": "They are blocked, but your report didn’t send. Please use Support in Settings instead."
            case "global_cap": "Today’s question limit is used up. Try tomorrow."
            case "no_wikipedia_summary": "There is no Wikipedia summary to answer from for this species."
            case "wikipedia_unavailable", "model_unavailable": "Busy right now. Try again in a few minutes."
            case "unauthorized": "Please sign in again."
            case "payload_too_large": "That request is too large."
            case "invalid_request": "Not accepted. Check what you typed."
            case "wrong_current_password": "Your current password is wrong. Nothing was changed."
            case "wrong_password": "That password is wrong. Your account was not deleted."
            case "confirm_mismatch": "Type DELETE in capitals to confirm. Your account was not deleted."
            case "google_expired": "That Google sign-in expired. Try again."
            case "google_failed": "Google sign-in didn’t work. Try again, or use your email and password."
            case "google_email": "Google can’t vouch for that address. Use a Gmail address, or your email and password."
            case "wrong_google_account": "That is a different Google account. Your account was not deleted."
            case "apple_failed": "Apple sign-in didn’t work. Try again, or use your email and password."
            case "apple_email": "Apple didn’t share a confirmed address. Use your email and password."
            case "wrong_apple_account": "That is a different Apple Account. Your account was not deleted."
            case "admin_account": "The admin account can’t be deleted here."
            default: "Something went wrong."
            }
        }
    }

    /// One JSON call. `token`: the bearer token, when signed in.
    static func call<T: Decodable>(_ path: String, body: (any Encodable)? = nil, token: String?,
                                   session: URLSession = .shared) async throws -> T {
        #if DEBUG
        if ShotDemo.wanted { throw Failure(status: 0, code: "network") } // pictures never reach the server
        #endif
        // From the plain string, so a query ("?range=7d") stays a query.
        guard let url = URL(string: baseURL.absoluteString + path) else { throw Failure(status: 0, code: "invalid_request") }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 45 // an AI answer can take a while
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw Failure(status: 0, code: "network") }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? "error"
            throw Failure(status: status, code: code)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// The session token in the iPhone's Keychain (this device only, readable after the first unlock so background
/// listening can use it), never in UserDefaults.
nonisolated enum SessionKeychain {
    private static let service = "com.sabihusman.Birdbrain.session"

    static func load() -> API.Session? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(API.Session.self, from: data)
    }

    static func save(_ session: API.Session?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(base as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
