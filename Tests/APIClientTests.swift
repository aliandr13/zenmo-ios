import Foundation
import Testing
@testable import ZenmoApp

extension UsesStubServer {
    /// `APIClient` against a stubbed server: error mapping, the refresh-and-retry on 401, single-flight refresh, when
    /// the session ends, and the session generation that keeps a late refresh from acting on another session.
    ///
    /// Nested in `UsesStubServer` (serialized): the URL stub is global. Tokens go to an in-memory store, never the
    /// Keychain.
    @Suite("APIClient")
    struct APIClientTests {
        private static let mePath = "/api/users/me"
        private static let refreshPath = "/api/auth/refresh"
        private static let logoutPath = "/api/auth/logout"
        private static let userJSON = json(#"{"userId": "u1", "email": "a@b.c"}"#)

        /// The token pair the stubbed refresh endpoint hands out.
        private static let rotatedTokens = json(#"{"accessToken": "new-access", "refreshToken": "new-refresh"}"#)

        // MARK: - Plain requests

        @Test("GET sends the Bearer token and decodes the body")
        func getDecodes() async throws {
            let server = StubServer { _, _ in (200, Self.userJSON) }
            let client = server.makeClient()
            await client.setTokens(access: "acc", refresh: "ref")

            let user: CurrentUser = try await client.get(Self.mePath)

            #expect(user.userId == "u1")
            let request = try #require(server.requests.first)
            #expect(request.method == "GET")
            #expect(request.authorization == "Bearer acc")
        }

        @Test("POST sends a JSON body; public endpoints send no Authorization header")
        func postPublicSendsBodyWithoutToken() async throws {
            let server = StubServer { _, _ in (200, Self.rotatedTokens) }
            let client = server.makeClient()
            await client.setTokens(access: "acc", refresh: "ref")

            let tokens: TokensResponse = try await client.postPublic(
                "/api/auth/login", body: LoginRequest(email: "a@b.c", password: "secret")
            )

            #expect(tokens.accessToken == "new-access")
            let request = try #require(server.requests.first)
            #expect(request.method == "POST")
            #expect(request.authorization == nil)
            let sent = try request.decodedBody(as: LoginRequest.self)
            #expect(sent.email == "a@b.c")
            #expect(sent.password == "secret")
        }

        @Test("A 4xx/5xx becomes httpError with the server's message")
        func errorMessageFromBody() async {
            let server = StubServer { _, _ in
                (409, json(#"{"status": 409, "message": "Account name already exists"}"#))
            }
            let client = server.makeClient()

            await #expect {
                let _: CurrentUser = try await client.get(Self.mePath)
            } throws: { error in
                guard case APIClientError.httpError(409, "Account name already exists") = error else { return false }
                return error.localizedDescription == "Account name already exists"
            }
        }

        @Test("A non-JSON error body falls back to a generic message with the status")
        func errorWithoutJSONBody() async {
            let server = StubServer { _, _ in (502, json("<html>Bad Gateway</html>")) }
            let client = server.makeClient()

            await #expect {
                let _: CurrentUser = try await client.get(Self.mePath)
            } throws: { error in
                guard case APIClientError.httpError(502, "Request failed (502)") = error else { return false }
                return true
            }
        }

        @Test("A 2xx with an unexpected body is a decoding error")
        func decodingError() async {
            let server = StubServer { _, _ in (200, json(#"{"unexpected": true}"#)) }
            let client = server.makeClient()

            await #expect {
                let _: CurrentUser = try await client.get(Self.mePath)
            } throws: { error in
                guard case APIClientError.decoding = error else { return false }
                return true
            }
        }

        @Test("DELETE succeeds on 204 with an empty body")
        func deleteNoContent() async throws {
            let server = StubServer { _, _ in (204, Data()) }
            let client = server.makeClient()
            await client.setTokens(access: "acc", refresh: "ref")

            try await client.delete("/api/transactions/t1")

            #expect(server.requests.map(\.method) == ["DELETE"])
        }

        // MARK: - Refresh on 401

        @Test("A 401 refreshes once with the stored refresh token and retries with the new access token")
        func refreshAndRetry() async throws {
            let server = StubServer { request, _ in
                switch request.url?.path {
                case Self.refreshPath:
                    return (200, Self.rotatedTokens)
                default:
                    let fresh = request.value(forHTTPHeaderField: "Authorization") == "Bearer new-access"
                    return fresh ? (200, Self.userJSON) : (401, Data())
                }
            }
            let store = InMemoryTokenStore(access: "old-access", refresh: "old-refresh")
            let client = server.makeClient(tokenStore: store)
            await client.setTokens(access: "old-access", refresh: "old-refresh")

            let user: CurrentUser = try await client.get(Self.mePath)

            #expect(user.userId == "u1")
            #expect(server.requests.map(\.path) == [Self.mePath, Self.refreshPath, Self.mePath])
            #expect(store.loadTokens()?.access == "new-access") // the rotated tokens persist
            #expect(store.loadTokens()?.refresh == "new-refresh")
            let refresh = try #require(server.requests(to: Self.refreshPath).first)
            #expect(refresh.authorization == nil)
            #expect(try refresh.decodedBody(as: RefreshRequest.self).refreshToken == "old-refresh")
            #expect(await client.accessToken == "new-access")
            #expect(await client.storedRefreshToken == "new-refresh")
        }

        @Test("Parallel 401s share one refresh (the back end rotates the refresh token)")
        func singleFlightRefresh() async throws {
            let server = StubServer { request, _ in
                switch request.url?.path {
                case Self.refreshPath:
                    // All five requests are sent with the old token. Each later 401 either joins the refresh in flight
                    // or skips it because the token already changed; both paths must end in one refresh.
                    return (200, Self.rotatedTokens)
                default:
                    let fresh = request.value(forHTTPHeaderField: "Authorization") == "Bearer new-access"
                    return fresh ? (200, Self.userJSON) : (401, Data())
                }
            }
            let client = server.makeClient()
            await client.setTokens(access: "old-access", refresh: "old-refresh")

            let users = try await withThrowingTaskGroup(of: CurrentUser.self) { group in
                for _ in 0..<5 {
                    group.addTask { try await client.get(Self.mePath) }
                }
                return try await group.reduce(into: []) { $0.append($1) }
            }

            #expect(users.count == 5)
            #expect(server.requests(to: Self.refreshPath).count == 1)
        }

        @Test("A request that still gets 401 after the refresh fails instead of looping")
        func noSecondRefresh() async throws {
            let server = StubServer { request, _ in
                request.url?.path == Self.refreshPath ? (200, Self.rotatedTokens) : (401, Data())
            }
            let client = server.makeClient()
            await client.setTokens(access: "old-access", refresh: "old-refresh")

            await #expect(throws: APIClientError.self) {
                let _: CurrentUser = try await client.get(Self.mePath)
            }
            #expect(server.requests.map(\.path) == [Self.mePath, Self.refreshPath, Self.mePath])
        }

        @Test("A rejected refresh token ends the session: tokens cleared, auth-failure handler called",
              arguments: [400, 401, 403, 404])
        func rejectedRefreshEndsSession(status: Int) async throws {
            let server = StubServer { request, _ in
                request.url?.path == Self.refreshPath ? (status, json(#"{"message": "Invalid refresh token"}"#))
                                                      : (401, Data())
            }
            let store = InMemoryTokenStore(access: "old-access", refresh: "old-refresh")
            let client = server.makeClient(tokenStore: store)
            let failures = Recorder<Int>()
            await client.setAuthFailureHandler { failures.append($0) }
            let generation = await client.setTokens(access: "old-access", refresh: "old-refresh")

            await #expect {
                let _: CurrentUser = try await client.get(Self.mePath)
            } throws: { error in
                guard case APIClientError.unauthorized = error else { return false }
                return true
            }

            #expect(failures.values == [generation])
            #expect(await client.accessToken == nil)
            #expect(await client.storedRefreshToken == nil)
            #expect(store.loadTokens() == nil)
        }

        @Test("A refresh that fails for a transient reason keeps the session", arguments: [408, 429, 500, 503])
        func transientRefreshFailureKeepsSession(status: Int) async throws {
            let server = StubServer { request, _ in
                request.url?.path == Self.refreshPath ? (status, Data()) : (401, Data())
            }
            let client = server.makeClient()
            let failures = Recorder<Int>()
            await client.setAuthFailureHandler { failures.append($0) }
            await client.setTokens(access: "old-access", refresh: "old-refresh")

            await #expect {
                let _: CurrentUser = try await client.get(Self.mePath)
            } throws: { error in
                guard case APIClientError.httpError(status, _) = error else { return false }
                return true
            }

            #expect(failures.values.isEmpty)
            #expect(await client.accessToken == "old-access")
            #expect(await client.storedRefreshToken == "old-refresh")
        }

        @Test("A network error during the refresh keeps the session")
        func offlineRefreshKeepsSession() async throws {
            let server = StubServer { request, _ in
                guard request.url?.path != Self.refreshPath else { throw URLError(.notConnectedToInternet) }
                return (401, Data())
            }
            let client = server.makeClient()
            let failures = Recorder<Int>()
            await client.setAuthFailureHandler { failures.append($0) }
            await client.setTokens(access: "old-access", refresh: "old-refresh")

            await #expect(throws: URLError.self) {
                let _: CurrentUser = try await client.get(Self.mePath)
            }

            #expect(failures.values.isEmpty)
            #expect(await client.storedRefreshToken == "old-refresh")
        }
    }
}

// MARK: - Session generation

extension UsesStubServer.APIClientTests {

    @Test("Logout while a refresh is in flight: the request fails and the rotated refresh token is revoked")
    func logoutDuringRefreshRevokesNewToken() async throws {
        let gate = Gate()
        let server = StubServer { request, _ in
            switch request.url?.path {
            case Self.refreshPath:
                gate.pass() // the test logs out here
                return (200, Self.rotatedTokens)
            case Self.logoutPath:
                return (204, Data())
            default:
                return (401, Data())
            }
        }
        let client = server.makeClient()
        await client.setTokens(access: "old-access", refresh: "old-refresh")

        let request = Task { () -> CurrentUser in try await client.get(Self.mePath) }
        await gate.waitUntilReached()
        #expect(await client.endSession() == "old-refresh")
        gate.open()

        await #expect {
            _ = try await request.value
        } throws: { error in
            guard case APIClientError.unauthorized = error else { return false }
            return true
        }

        let revoke = try #require(server.requests(to: Self.logoutPath).first)
        #expect(try revoke.decodedBody(as: RefreshRequest.self).refreshToken == "new-refresh")
        #expect(await client.accessToken == nil)
        #expect(await client.storedRefreshToken == nil)
        #expect(server.requests(to: Self.mePath).count == 1) // not retried under the ended session
    }

    @Test("A 401 from the previous session neither refreshes nor retries under a new login")
    func staleUnauthorizedAfterRelogin() async throws {
        let gate = Gate()
        let server = StubServer { request, _ in
            if request.url?.path == Self.mePath,
               request.value(forHTTPHeaderField: "Authorization") == "Bearer first-access" {
                gate.pass() // the test logs in as another user here
                return (401, Data())
            }
            return (200, Self.rotatedTokens)
        }
        let client = server.makeClient()
        await client.setTokens(access: "first-access", refresh: "first-refresh")

        let request = Task { () -> CurrentUser in try await client.get(Self.mePath) }
        await gate.waitUntilReached()
        await client.setTokens(access: "second-access", refresh: "second-refresh")
        gate.open()

        await #expect {
            _ = try await request.value
        } throws: { error in
            guard case APIClientError.unauthorized = error else { return false }
            return true
        }

        #expect(server.requests(to: Self.refreshPath).isEmpty)
        #expect(await client.accessToken == "second-access")
        #expect(await client.storedRefreshToken == "second-refresh")
    }

    @Test("setTokens starts a new generation each time")
    func generationsIncrease() async {
        let client = StubServer { _, _ in (200, Data()) }.makeClient()
        let first = await client.setTokens(access: "a1", refresh: "r1")
        let second = await client.setTokens(access: "a2", refresh: "r2")
        #expect(second > first)
    }
}
