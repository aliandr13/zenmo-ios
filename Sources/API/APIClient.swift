import Foundation

enum APIClientError: LocalizedError, Sendable {
    case unauthorized
    case httpError(Int, String)
    case decoding(any Error)
    case invalidURL

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "Session expired. Please log in again."
        case .httpError(_, let msg):
            return msg
        case .decoding(let e):
            return "Unexpected server response: \(e.localizedDescription)"
        case .invalidURL:
            return "Invalid URL"
        }
    }
}

actor APIClient {
    static let shared = APIClient()
    private init() {}

    private let session = URLSession.shared
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    #if DEBUG
    var baseURL = "http://localhost:8080"
    #else
    let baseURL = "https://zenmo.fyi"
    #endif

    private(set) var accessToken: String?
    private(set) var storedRefreshToken: String?

    /// The refresh in progress. Parallel 401s await this one task instead of each refreshing: the back end
    /// rotates the refresh token on every use, so a second refresh with the old token would be rejected.
    private var refreshTask: Task<Void, Error>?

    /// Called after the server rejected the refresh token (the session is over and the tokens are cleared).
    private var onAuthFailure: (@Sendable () async -> Void)?

    func setTokens(access: String, refresh: String) {
        accessToken = access
        storedRefreshToken = refresh
    }

    func clearTokens() {
        accessToken = nil
        storedRefreshToken = nil
    }

    func setAuthFailureHandler(_ handler: @escaping @Sendable () async -> Void) {
        onAuthFailure = handler
    }

    /// Clears the tokens (memory + Keychain) and returns the refresh token they held, so it can be revoked.
    func endSession() -> String? {
        let refresh = storedRefreshToken
        clearTokens()
        KeychainService.clearTokens()
        return refresh
    }

    // MARK: - Public interface

    func get<T: Decodable & Sendable>(_ path: String) async throws -> T {
        let url = try makeURL(path)
        return try await withAuth { token in
            try await self.execute(url: url, method: "GET", body: nil, token: token)
        }
    }

    func post<B: Encodable & Sendable, T: Decodable & Sendable>(_ path: String, body: B) async throws -> T {
        let url = try makeURL(path)
        let encoded = try encoder.encode(body)
        return try await withAuth { token in
            try await self.execute(url: url, method: "POST", body: encoded, token: token)
        }
    }

    func put<B: Encodable & Sendable, T: Decodable & Sendable>(_ path: String, body: B) async throws -> T {
        let url = try makeURL(path)
        let encoded = try encoder.encode(body)
        return try await withAuth { token in
            try await self.execute(url: url, method: "PUT", body: encoded, token: token)
        }
    }

    func delete(_ path: String) async throws {
        let url = try makeURL(path)
        try await withAuth { token in
            try await self.executeVoid(url: url, method: "DELETE", body: nil, token: token)
        }
    }

    /// For auth endpoints that don't carry a Bearer token (login, register, refresh).
    func postPublic<B: Encodable & Sendable, T: Decodable & Sendable>(_ path: String, body: B) async throws -> T {
        let url = try makeURL(path)
        let encoded = try encoder.encode(body)
        return try await execute(url: url, method: "POST", body: encoded, token: nil)
    }

    /// For auth endpoints without a Bearer token that return no body (logout).
    func postPublicVoid<B: Encodable & Sendable>(_ path: String, body: B) async throws {
        let url = try makeURL(path)
        let encoded = try encoder.encode(body)
        try await executeVoid(url: url, method: "POST", body: encoded, token: nil)
    }

    // MARK: - Private

    /// Sends a request with the current access token. On a 401 it refreshes once (unless another caller already
    /// refreshed since this request was sent) and retries once.
    private func withAuth<T: Sendable>(_ send: (String?) async throws -> T) async throws -> T {
        let token = accessToken
        do {
            return try await send(token)
        } catch APIClientError.unauthorized {
            if accessToken == token {
                try await refreshTokens()
            }
            return try await send(accessToken)
        }
    }

    /// Single-flight refresh: the first caller starts it, the others await the same task.
    private func refreshTokens() async throws {
        if let running = refreshTask {
            return try await running.value
        }
        let task = Task { try await performRefresh() }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }

    /// Logs out only when the server rejects the refresh token (400/401). Network and other errors are rethrown
    /// and the tokens are kept: the session may still be valid.
    private func performRefresh() async throws {
        guard let refresh = storedRefreshToken else { throw APIClientError.unauthorized }
        let url = try makeURL("/api/auth/refresh")
        let encoded = try encoder.encode(RefreshRequest(refreshToken: refresh))
        let tokens: TokensResponse
        do {
            tokens = try await execute(url: url, method: "POST", body: encoded, token: nil)
        } catch APIClientError.unauthorized, APIClientError.httpError(400, _) {
            if storedRefreshToken == refresh {
                await expireSession()
            }
            throw APIClientError.unauthorized
        }
        // The user may have logged out (or logged in again) while the refresh was in flight.
        guard storedRefreshToken == refresh else { throw APIClientError.unauthorized }
        setTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
        KeychainService.saveTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
    }

    private func expireSession() async {
        clearTokens()
        KeychainService.clearTokens()
        await onAuthFailure?()
    }

    private func execute<T: Decodable & Sendable>(
        url: URL, method: String, body: Data?, token: String?
    ) async throws -> T {
        let (data, response) = try await session.data(for: buildRequest(url: url, method: method, body: body, token: token))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw APIClientError.unauthorized }
        guard (200..<300).contains(status) else {
            let msg = (try? decoder.decode(APIErrorBody.self, from: data))?.message ?? "Request failed (\(status))"
            throw APIClientError.httpError(status, msg)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIClientError.decoding(error)
        }
    }

    private func executeVoid(url: URL, method: String, body: Data?, token: String?) async throws {
        let (data, response) = try await session.data(for: buildRequest(url: url, method: method, body: body, token: token))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw APIClientError.unauthorized }
        guard (200..<300).contains(status) else {
            let msg = (try? decoder.decode(APIErrorBody.self, from: data))?.message ?? "Request failed (\(status))"
            throw APIClientError.httpError(status, msg)
        }
    }

    private func buildRequest(url: URL, method: String, body: Data?, token: String?) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        return req
    }

    private func makeURL(_ path: String) throws -> URL {
        guard let url = URL(string: baseURL + path) else { throw APIClientError.invalidURL }
        return url
    }
}
