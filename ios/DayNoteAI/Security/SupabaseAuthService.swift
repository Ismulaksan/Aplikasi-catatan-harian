import Foundation
import DayNoteCore

public struct SupabaseSessionUser: Codable, Equatable, Sendable {
    public var id: UUID
    public var email: String
    public var role: String
    public var authProvider: String
}

public enum AuthSessionState: Equatable, Sendable {
    case unauthenticated
    case authenticated(SupabaseSessionUser)
    case localOfflineGuest

    public var isAuthorizedForProtectedCloudRoutes: Bool {
        if case .authenticated = self { return true }
        return false
    }

    public var canEnterApp: Bool {
        switch self {
        case .authenticated, .localOfflineGuest: return true
        case .unauthenticated: return false
        }
    }
}

public enum SupabaseAuthError: Error, LocalizedError, Sendable {
    case notConfigured
    case insecureTransport
    case invalidCredentials(String)
    case emailConfirmationRequired
    case networkError(String)
    case decodingError

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Configure your Supabase Project URL and Publishable Key (sb_publishable_...) first."
        case .insecureTransport:
            return "HTTPS (TLS) is required for Supabase Auth endpoints."
        case let .invalidCredentials(msg):
            return msg
        case .emailConfirmationRequired:
            return "Account created! Please check your email to confirm your address before signing in."
        case let .networkError(msg):
            return "Network error: \(msg)"
        case .decodingError:
            return "Unexpected response from Supabase Auth."
        }
    }
}

/// Native iOS Supabase Auth (GoTrue) client following 2025/2026 security best practices:
/// - Uses ONLY the Publishable Key (`sb_publishable_...`), NEVER `service_role` or `sb_secret_...`.
/// - Persists access & refresh tokens exclusively in Apple Keychain (`KeychainService`).
/// - Revokes active sessions via `/auth/v1/logout` on sign-out and verifies sessions via `/auth/v1/user`.
@MainActor
public final class SupabaseAuthService: ObservableObject {
    @Published public private(set) var sessionState: AuthSessionState = .unauthenticated
    @Published public private(set) var isBusy: Bool = false
    @Published public var lastError: String?

    private let keychain: KeychainService
    private let session: URLSession

    public static let urlDefaultsKey = "daynote.supabase.url"
    public static let publishableKeyDefaultsKey = "daynote.supabase.publishable_key"

    public init(keychain: KeychainService = KeychainService(), session: URLSession = .shared) {
        self.keychain = keychain
        self.session = session
    }

    public var supabaseURLString: String {
        get { UserDefaults.standard.string(forKey: Self.urlDefaultsKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmed, forKey: Self.urlDefaultsKey) }
    }

    /// Public publishable key (`sb_publishable_...`). Never store secret keys on iOS.
    public var publishableKey: String {
        get { UserDefaults.standard.string(forKey: Self.publishableKeyDefaultsKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmed, forKey: Self.publishableKeyDefaultsKey) }
    }

    public var isSupabaseConfigured: Bool {
        !supabaseURLString.isEmpty && !publishableKey.isEmpty
    }

    /// Attempts to restore and verify a stored Keychain session on launch.
    public func restoreSession() async {
        guard let token = keychain.getString(for: .accessToken), !token.isEmpty else {
            sessionState = .unauthenticated
            return
        }
        guard isSupabaseConfigured else {
            sessionState = .unauthenticated
            return
        }
        do {
            let user = try await verifyCurrentUser(accessToken: token)
            sessionState = .authenticated(user)
        } catch {
            // Try silent refresh once before requiring sign-in
            if let refresh = keychain.getString(for: .refreshToken), !refresh.isEmpty {
                do {
                    let user = try await refreshSession(refreshToken: refresh)
                    sessionState = .authenticated(user)
                    return
                } catch {
                    keychain.delete(.accessToken)
                    keychain.delete(.refreshToken)
                }
            }
            sessionState = .unauthenticated
        }
    }

    public func continueOfflineLocalOnly() {
        lastError = nil
        sessionState = .localOfflineGuest
    }

    public func signUp(email: String, password: String, displayName: String) async throws {
        isBusy = true
        lastError = nil
        defer { isBusy = false }

        struct Payload: Encodable {
            let email: String
            let password: String
            let data: [String: String]
        }
        let body = Payload(email: email.trimmed.lowercased(), password: password, data: ["display_name": displayName.trimmed])
        let resp: GoTrueTokenResponse = try await request(path: "/auth/v1/signup", method: "POST", body: body)
        guard let access = resp.access_token, let refresh = resp.refresh_token, let user = resp.user else {
            throw SupabaseAuthError.emailConfirmationRequired
        }
        try persistTokens(access: access, refresh: refresh)
        sessionState = .authenticated(SupabaseSessionUser(id: user.id, email: user.email ?? email, role: user.role ?? "authenticated", authProvider: "supabase"))
    }

    public func signIn(email: String, password: String) async throws {
        isBusy = true
        lastError = nil
        defer { isBusy = false }

        struct Payload: Encodable { let email: String; let password: String }
        let resp: GoTrueTokenResponse = try await request(
            path: "/auth/v1/token?grant_type=password",
            method: "POST",
            body: Payload(email: email.trimmed.lowercased(), password: password)
        )
        guard let access = resp.access_token, let refresh = resp.refresh_token, let user = resp.user else {
            throw SupabaseAuthError.decodingError
        }
        try persistTokens(access: access, refresh: refresh)
        sessionState = .authenticated(SupabaseSessionUser(id: user.id, email: user.email ?? email, role: user.role ?? "authenticated", authProvider: "supabase"))
    }

    public func signInWithApple(idToken: String, nonce: String? = nil) async throws {
        isBusy = true
        lastError = nil
        defer { isBusy = false }

        struct Payload: Encodable { let provider: String; let id_token: String; let nonce: String? }
        let resp: GoTrueTokenResponse = try await request(
            path: "/auth/v1/token?grant_type=id_token",
            method: "POST",
            body: Payload(provider: "apple", id_token: idToken, nonce: nonce)
        )
        guard let access = resp.access_token, let refresh = resp.refresh_token, let user = resp.user else {
            throw SupabaseAuthError.decodingError
        }
        try persistTokens(access: access, refresh: refresh)
        sessionState = .authenticated(SupabaseSessionUser(id: user.id, email: user.email ?? "", role: user.role ?? "authenticated", authProvider: "supabase"))
    }

    public func signOut() async {
        isBusy = true
        defer { isBusy = false }

        if let token = keychain.getString(for: .accessToken), isSupabaseConfigured {
            let _: EmptyJSON? = try? await request(path: "/auth/v1/logout", method: "POST", body: EmptyJSON(), bearerToken: token)
        }
        keychain.delete(.accessToken)
        keychain.delete(.refreshToken)
        sessionState = .unauthenticated
    }

    // MARK: Private GoTrue Helpers

    private func verifyCurrentUser(accessToken: String) async throws -> SupabaseSessionUser {
        let user: GoTrueUser = try await request(path: "/auth/v1/user", method: "GET", body: Optional<EmptyJSON>.none, bearerToken: accessToken)
        return SupabaseSessionUser(id: user.id, email: user.email ?? "", role: user.role ?? "authenticated", authProvider: "supabase")
    }

    private func refreshSession(refreshToken: String) async throws -> SupabaseSessionUser {
        struct Payload: Encodable { let refresh_token: String }
        let resp: GoTrueTokenResponse = try await request(
            path: "/auth/v1/token?grant_type=refresh_token",
            method: "POST",
            body: Payload(refresh_token: refreshToken)
        )
        guard let access = resp.access_token, let refresh = resp.refresh_token, let user = resp.user else {
            throw SupabaseAuthError.decodingError
        }
        try persistTokens(access: access, refresh: refresh)
        return SupabaseSessionUser(id: user.id, email: user.email ?? "", role: user.role ?? "authenticated", authProvider: "supabase")
    }

    private func persistTokens(access: String, refresh: String) throws {
        try keychain.setString(access, for: .accessToken)
        try keychain.setString(refresh, for: .refreshToken)
    }

    private func request<Body: Encodable, Output: Decodable>(
        path: String,
        method: String,
        body: Body?,
        bearerToken: String? = nil
    ) async throws -> Output {
        guard isSupabaseConfigured else { throw SupabaseAuthError.notConfigured }
        guard let base = URL(string: supabaseURLString), let url = URL(string: path, relativeTo: base) else {
            throw SupabaseAuthError.notConfigured
        }
        if let host = url.host, host != "localhost", host != "127.0.0.1", url.scheme?.lowercased() != "https" {
            throw SupabaseAuthError.insecureTransport
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue(publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearerToken {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw SupabaseAuthError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw SupabaseAuthError.networkError("Invalid HTTP response.")
        }
        guard (200 ... 299).contains(http.statusCode) else {
            let errObj = try? JSONDecoder().decode(GoTrueErrorBody.self, from: data)
            let msg = errObj?.msg ?? errObj?.error_description ?? errObj?.message ?? "Authentication failed (\(http.statusCode))."
            throw SupabaseAuthError.invalidCredentials(msg)
        }
        if data.isEmpty, Output.self == EmptyJSON.self {
            return EmptyJSON() as! Output
        }
        do {
            return try JSONDecoder().decode(Output.self, from: data)
        } catch {
            throw SupabaseAuthError.decodingError
        }
    }
}

private struct EmptyJSON: Codable {}

private struct GoTrueUser: Decodable {
    let id: UUID
    let email: String?
    let role: String?
}

private struct GoTrueTokenResponse: Decodable {
    let access_token: String?
    let refresh_token: String?
    let user: GoTrueUser?
}

private struct GoTrueErrorBody: Decodable {
    let msg: String?
    let error_description: String?
    let message: String?
}
