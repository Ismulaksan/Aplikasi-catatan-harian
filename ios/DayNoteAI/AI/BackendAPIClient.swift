import Foundation
import DayNoteCore

public enum BackendAPIError: Error, LocalizedError, Sendable {
    case notConfigured
    case unauthenticated
    case invalidURL
    case networkFailure(String)
    case serverError(statusCode: Int, message: String)
    case conflict(String)
    case decodingFailed

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "Cloud AI backend URL is not configured."
        case .unauthenticated: return "Your session has expired. Please sign in again."
        case .invalidURL: return "Invalid backend server URL."
        case let .networkFailure(m): return "Network request failed: \(m)"
        case let .serverError(code, msg): return "Server error (\(code)): \(msg)"
        case let .conflict(msg): return "Sync conflict: \(msg)"
        case .decodingFailed: return "Failed to parse server response."
        }
    }
}

public struct BackendChatRequest: Codable, Sendable {
    public var message: String
    public var language: String
    public var personality: String
    public var systemPrompt: String
    public var conversationID: UUID
    public var allowedMemorySummaries: [String]
}

public struct BackendChatResponse: Codable, Sendable {
    public var reply: String
    public var provider: String
    public var model: String
}

public struct AuthTokenResponse: Codable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var userID: UUID

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case userID = "user_id"
    }
}

/// Secure TLS HTTP client for the DAYNOTE AI FastAPI backend (spec §23.2, §25, §26).
/// Never embeds AI provider API keys inside the iOS binary — authenticates via short-lived Bearer JWTs
/// stored exclusively in Apple Keychain Services.
public final class BackendAPIClient: Sendable {
    private let keychain: KeychainService
    private let session: URLSession
    private let baseURLProvider: @Sendable () -> String

    public init(
        keychain: KeychainService = KeychainService(),
        session: URLSession = .shared,
        baseURLProvider: @escaping @Sendable () -> String
    ) {
        self.keychain = keychain
        self.session = session
        self.baseURLProvider = baseURLProvider
    }

    public var isConfiguredAndAuthenticated: Bool {
        let raw = baseURLProvider().trimmed
        return !raw.isEmpty && URL(string: raw) != nil && keychain.getString(for: .accessToken) != nil
    }

    public func signIn(email: String, displayName: String, appleIdentityToken: String? = nil) async throws -> AuthTokenResponse {
        struct Payload: Codable {
            var email: String
            var display_name: String
            var apple_identity_token: String?
        }
        let body = Payload(email: email, display_name: displayName, apple_identity_token: appleIdentityToken)
        let response: AuthTokenResponse = try await request(path: "/api/v1/auth/sign-in", method: "POST", body: body, requiresAuth: false)
        try keychain.setString(response.accessToken, for: .accessToken)
        try keychain.setString(response.refreshToken, for: .refreshToken)
        return response
    }

    public func signOut() async {
        if keychain.getString(for: .accessToken) != nil {
            let _: [String: String]? = try? await request(path: "/api/v1/auth/sign-out", method: "POST", body: Optional<String>.none, requiresAuth: true)
        }
        keychain.delete(.accessToken)
        keychain.delete(.refreshToken)
    }

    public func sendChat(_ payload: BackendChatRequest) async throws -> BackendChatResponse {
        try await request(path: "/api/v1/ai/chat", method: "POST", body: payload, requiresAuth: true)
    }

    public func deleteRemoteMemory(id: UUID) async throws {
        let _: [String: String] = try await request(path: "/api/v1/memory/\(id.uuidString)", method: "DELETE", body: Optional<String>.none, requiresAuth: true)
    }

    public func replaySyncOperation(_ op: PendingSyncOperation) async throws {
        let path: String
        switch op.entityType {
        case "note": path = "/api/v1/notes"
        case "task": path = "/api/v1/tasks"
        case "memory": path = "/api/v1/memory"
        case "project": path = "/api/v1/projects"
        default: path = "/api/v1/notes"
        }
        if op.operation == "delete" {
            let _: [String: String] = try await request(path: "\(path)/\(op.entityID.uuidString)", method: "DELETE", body: Optional<String>.none, requiresAuth: true)
        } else {
            struct RawSyncEnvelope: Codable { var id: UUID; var payload_json: String }
            let _: [String: String] = try await request(path: path, method: "POST", body: RawSyncEnvelope(id: op.entityID, payload_json: op.payloadJSON), requiresAuth: true)
        }
    }

    // MARK: Core Transport

    private func request<Body: Encodable, Output: Decodable>(
        path: String,
        method: String,
        body: Body?,
        requiresAuth: Bool
    ) async throws -> Output {
        let rawBase = baseURLProvider().trimmed
        guard !rawBase.isEmpty else { throw BackendAPIError.notConfigured }
        guard let base = URL(string: rawBase), let url = URL(string: path, relativeTo: base) else {
            throw BackendAPIError.invalidURL
        }

        // Enforce TLS for all non-localhost URLs (spec §26).
        if let host = url.host, host != "localhost", host != "127.0.0.1", url.scheme?.lowercased() != "https" {
            throw BackendAPIError.serverError(statusCode: 0, message: "HTTPS (TLS) is required for remote servers.")
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if requiresAuth {
            guard let token = keychain.getString(for: .accessToken) else { throw BackendAPIError.unauthenticated }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let body {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            req.httpBody = try encoder.encode(body)
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw BackendAPIError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw BackendAPIError.networkFailure("Invalid HTTP response.")
        }

        if http.statusCode == 401 { throw BackendAPIError.unauthenticated }
        if http.statusCode == 409 {
            let msg = String(data: data, encoding: .utf8) ?? "Resource version conflict"
            throw BackendAPIError.conflict(msg)
        }
        guard (200 ... 299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Request rejected"
            throw BackendAPIError.serverError(statusCode: http.statusCode, message: msg)
        }

        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(Output.self, from: data)
        } catch {
            throw BackendAPIError.decodingFailed
        }
    }
}
