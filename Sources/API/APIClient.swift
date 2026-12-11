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
        case .decoding(let error):
            return "Unexpected server response: \(error.localizedDescription)"
        case .invalidURL:
            return "Invalid URL"
        }
    }
}

private extension APIClientError {
    /// A response to `/api/auth/refresh` that means the refresh token will never work again: 401 or any other 4xx
    /// except 408 (timeout) and 429 (rate limit), which are worth retrying.
    var rejectsRefreshToken: Bool {
        switch self {
        case .unauthorized:
            return true
        case .httpError(let status, _):
            return (400..<500).contains(status) && status != 408 && status != 429
        case .decoding, .invalidURL:
            return false
        }
    }
}

actor APIClient {
    static let shared = APIClient(session: .shared, tokenStore: KeychainService())

    /// For tests only (they pass a session whose `URLProtocol` stubs the server and an in-memory token store): the
    /// app must use `shared`. A second client would have its own refresh task and generation, so its refresh would not
    /// be single-flight with `shared`'s and would rotate the refresh token under it.
    init(session: URLSession, tokenStore: any TokenStore) {
        self.session = session
        self.tokenStore = tokenStore
    }

    private let session: URLSession
    /// Where a refresh saves the rotated tokens and an ended session clears them (the Keychain in the app).
    private let tokenStore: any TokenStore
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    #if DEBUG && targetEnvironment(simulator)
    var baseURL = "http://localhost:8080"
    #elseif DEBUG
    // On a device localhost is the phone itself: reach the Mac by its Bonjour name (ZENMO_DEV_HOST, set in the
    // git-ignored Config/Local.xcconfig). ATS allows plain HTTP to .local hosts without an exception.
    var baseURL = "http://\(APIClient.devHost):8080"
    #else
    let baseURL = "https://zenmo.fyi"
    #endif

    #if DEBUG && !targetEnvironment(simulator)
    /// `ZenmoDevHost` from the Info.plist; localhost when it is missing or empty.
    private static var devHost: String {
        let host = (Bundle.main.object(forInfoDictionaryKey: "ZenmoDevHost") as? String)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return host.isEmpty ? "localhost" : host
    }
    #endif

    private(set) var accessToken: String?
    private(set) var storedRefreshToken: String?

    /// Changes on every login, restore and logout, but not on a refresh. A request, a refresh or an expiry that
    /// started under one generation must not act on another session (possibly another user).
    private var generation = 0

    /// The refresh in progress. Parallel 401s await this one task instead of each refreshing: the back end
    /// rotates the refresh token on every use, so a second refresh with the old token would be rejected.
    private var refreshTask: (generation: Int, task: Task<Void, Error>)?

    /// Called with the expired generation after the server rejected that session's refresh token (its tokens are
    /// already cleared).
    private var onAuthFailure: (@Sendable (Int) async -> Void)?

    /// Starts a new session with these tokens and returns its generation.
    @discardableResult
    func setTokens(access: String, refresh: String) -> Int {
        accessToken = access
        storedRefreshToken = refresh
        generation += 1
        return generation
    }

    func setAuthFailureHandler(_ handler: @escaping @Sendable (Int) async -> Void) {
        onAuthFailure = handler
    }

    /// For tests: whether an auth-failure handler is registered.
    var hasAuthFailureHandler: Bool { onAuthFailure != nil }

    /// Ends the session: clears the tokens (memory + token store) and returns the refresh token they held, so it can be
    /// revoked.
    func endSession() -> String? {
        let refresh = storedRefreshToken
        clearTokens()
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

    /// Sends a request with the current access token. On a 401 it refreshes once (unless another caller of the same
    /// session already refreshed since this request was sent) and retries once. It never retries under another
    /// session: after a logout or a new login the request fails with `.unauthorized`.
    private func withAuth<T: Sendable>(_ send: (String?) async throws -> T) async throws -> T {
        let sentGeneration = generation
        let token = accessToken
        do {
            return try await send(token)
        } catch APIClientError.unauthorized {
            guard generation == sentGeneration else { throw APIClientError.unauthorized }
            if accessToken == token {
                try await refreshTokens()
            }
            guard generation == sentGeneration, let fresh = accessToken else { throw APIClientError.unauthorized }
            return try await send(fresh)
        }
    }

    /// Single-flight refresh: the first caller of a session starts it, the others await the same task.
    private func refreshTokens() async throws {
        if let running = refreshTask, running.generation == generation {
            return try await running.task.value
        }
        let current = generation
        // The task clears itself as soon as the refresh ends, so a later 401 starts a new refresh instead of joining a
        // finished one (and getting its stale error). The body runs on this actor only after `refreshTask` is set.
        let task = Task {
            defer {
                if refreshTask?.generation == current { refreshTask = nil }
            }
            try await performRefresh(generation: current)
        }
        refreshTask = (current, task)
        try await task.value
    }

    /// Logs out only when the refresh token is rejected: any 4xx except 408/429 (the back end answers 400/401; a
    /// proxy may answer e.g. 403/404). Network errors, 5xx, 408 and 429 are rethrown and the tokens are kept: the
    /// session may still be valid.
    private func performRefresh(generation refreshGeneration: Int) async throws {
        guard generation == refreshGeneration, let refresh = storedRefreshToken else {
            throw APIClientError.unauthorized
        }
        let url = try makeURL("/api/auth/refresh")
        let encoded = try encoder.encode(RefreshRequest(refreshToken: refresh))
        let tokens: TokensResponse
        do {
            tokens = try await execute(url: url, method: "POST", body: encoded, token: nil)
        } catch let error as APIClientError where error.rejectsRefreshToken {
            if generation == refreshGeneration {
                await expireSession()
            }
            throw APIClientError.unauthorized
        }
        guard generation == refreshGeneration else {
            // The user logged out (or logged in again) while the refresh was in flight. Logout revoked the old
            // token, which the server had already rotated, so revoke the new one too or it stays valid for 7 days.
            try? await postPublicVoid("/api/auth/logout", body: RefreshRequest(refreshToken: tokens.refreshToken))
            throw APIClientError.unauthorized
        }
        accessToken = tokens.accessToken
        storedRefreshToken = tokens.refreshToken
        tokenStore.saveTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
    }

    private func expireSession() async {
        let expired = generation
        clearTokens()
        await onAuthFailure?(expired)
    }

    /// Clears the tokens (memory + token store) and starts a new, empty generation.
    private func clearTokens() {
        accessToken = nil
        storedRefreshToken = nil
        tokenStore.clearTokens()
        generation += 1
    }

    private func execute<T: Decodable & Sendable>(
        url: URL, method: String, body: Data?, token: String?
    ) async throws -> T {
        let request = buildRequest(url: url, method: method, body: body, token: token)
        let (data, response) = try await session.data(for: request)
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
        let request = buildRequest(url: url, method: method, body: body, token: token)
        let (data, response) = try await session.data(for: request)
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
