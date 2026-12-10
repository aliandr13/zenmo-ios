import Foundation
import Testing
@testable import ZenmoApp

extension UsesStubServer {
    /// `AuthStore` against a stubbed server and an in-memory token store: restoring the saved session at launch,
    /// login / register, logout, and what happens when the server rejects the session.
    @Suite("AuthStore")
    @MainActor
    struct AuthStoreTests {
        nonisolated static let mePath = "/api/auth/me"
        nonisolated static let refreshPath = "/api/auth/refresh"
        nonisolated static let logoutPath = "/api/auth/logout"
        nonisolated static let userJSON = json(#"{"userId": "u1", "email": "a@b.c"}"#)
        nonisolated static let loginTokens = json(#"{"accessToken": "login-access", "refreshToken": "login-refresh"}"#)
        nonisolated static let rotatedTokens = json(#"{"accessToken": "new-access", "refreshToken": "new-refresh"}"#)

        private func savedSession() -> InMemoryTokenStore {
            InMemoryTokenStore(access: "saved-access", refresh: "saved-refresh")
        }

        // MARK: - Restore at launch

        @Test("No saved session: login screen, nothing sent")
        func startWithoutSavedSession() async {
            let server = StubServer { _, _ in (500, Data()) }
            let tokens = InMemoryTokenStore()
            let client = server.makeClient(tokenStore: tokens)
            let store = AuthStore(client: client, tokenStore: tokens)
            #expect(store.isRestoring)

            await store.start()

            #expect(!store.isRestoring)
            #expect(!store.isAuthenticated)
            #expect(store.restoreError == nil)
            #expect(server.requests.isEmpty)
            #expect(await client.hasAuthFailureHandler)
        }

        @Test("A saved session is restored with its access token; start() runs once")
        func restoresSavedSession() async throws {
            let server = StubServer { _, _ in (200, Self.userJSON) }
            let tokens = savedSession()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)

            await store.start()
            await store.start()

            #expect(store.currentUser?.email == "a@b.c")
            #expect(store.isAuthenticated)
            #expect(!store.isRestoring)
            let meRequest = try #require(server.requests.first)
            #expect(server.calls == ["GET \(Self.mePath)"])
            #expect(meRequest.authorization == "Bearer saved-access")
        }

        @Test("Cancelling the caller of start() (its window closed) doesn't cancel the restore; a second caller waits")
        func restoreOutlivesCancelledCaller() async throws {
            let gate = Gate()
            let server = StubServer { _, _ in
                gate.pass() // the test cancels the first caller here
                return (200, Self.userJSON)
            }
            let tokens = savedSession()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)

            let firstWindow = Task { await store.start() }
            await gate.waitUntilReached()
            firstWindow.cancel()
            let secondWindow = Task { await store.start() }
            gate.open()
            await firstWindow.value
            await secondWindow.value

            #expect(store.currentUser?.userId == "u1")
            #expect(store.restoreError == nil)
            #expect(!store.isRestoring)
            #expect(server.calls == ["GET \(Self.mePath)"])
        }

        @Test("A rejected refresh token at launch: logged out, saved tokens cleared")
        func rejectedSessionAtLaunch() async {
            let server = StubServer { _, _ in (401, Data()) } // /me, then the refresh
            let tokens = savedSession()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)

            await store.start()

            #expect(!store.isAuthenticated)
            #expect(store.restoreError == nil)
            #expect(tokens.loadTokens() == nil)
            // APIClient already cleared the tokens, so there is nothing left to revoke.
            #expect(server.calls == ["GET \(Self.mePath)", "POST \(Self.refreshPath)"])
        }

        @Test("A 401 even after a successful refresh: logged out, and the new refresh token is revoked")
        func unauthorizedAfterRefresh() async throws {
            let server = StubServer { request, _ in
                switch request.url?.path {
                case Self.refreshPath: (200, Self.rotatedTokens)
                case Self.logoutPath: (204, Data())
                default: (401, Data())
                }
            }
            let tokens = savedSession()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)

            await store.start()

            #expect(!store.isAuthenticated)
            #expect(store.restoreError == nil)
            #expect(tokens.loadTokens() == nil)
            let revoke = try #require(server.requests(to: Self.logoutPath).first)
            #expect(try revoke.decodedBody(as: RefreshRequest.self).refreshToken == "new-refresh")
        }

        @Test("Server unreachable at launch: the session is kept, Retry restores it")
        func transientFailureThenRetry() async {
            let reachable = Locked(false)
            let server = StubServer { _, _ in
                guard reachable.value else { throw URLError(.notConnectedToInternet) }
                return (200, Self.userJSON)
            }
            let tokens = savedSession()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)

            await store.start()

            #expect(!store.isAuthenticated)
            #expect(store.restoreError != nil)
            #expect(!store.isRestoring)
            #expect(tokens.loadTokens()?.refresh == "saved-refresh")

            reachable.value = true
            await store.retryRestore()

            #expect(store.currentUser?.userId == "u1")
            #expect(store.restoreError == nil)
            #expect(!store.isRestoring)
        }

        @Test("A 5xx at launch keeps the session too")
        func serverErrorKeepsSession() async {
            let server = StubServer { _, _ in (503, json(#"{"message": "Down for maintenance"}"#)) }
            let tokens = savedSession()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)

            await store.start()

            #expect(store.restoreError == "Down for maintenance")
            #expect(tokens.loadTokens()?.access == "saved-access")
        }

        // MARK: - Login, register, logout

        @Test("Login and register save the tokens, then load the user with the new access token",
              arguments: ["/api/auth/login", "/api/auth/register"])
        func loginOrRegister(path: String) async throws {
            let server = StubServer { request, _ in
                request.url?.path == Self.mePath ? (200, Self.userJSON) : (200, Self.loginTokens)
            }
            let tokens = InMemoryTokenStore()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)

            if path == "/api/auth/login" {
                try await store.login(email: "a@b.c", password: "secret")
            } else {
                try await store.register(email: "a@b.c", password: "secret")
            }

            #expect(store.isAuthenticated)
            #expect(!store.isLoading)
            #expect(tokens.loadTokens()?.access == "login-access")
            #expect(tokens.loadTokens()?.refresh == "login-refresh")
            #expect(server.calls == ["POST \(path)", "GET \(Self.mePath)"])
            #expect(server.requests(to: Self.mePath).first?.authorization == "Bearer login-access")
            let sent = try #require(server.requests(to: path).first)
            #expect(try sent.decodedBody(as: LoginRequest.self).email == "a@b.c")
        }

        @Test("Wrong password: the error is thrown, nothing saved")
        func loginRejected() async {
            let server = StubServer { _, _ in (401, Data()) }
            let tokens = InMemoryTokenStore()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)

            await #expect(throws: APIClientError.self) {
                try await store.login(email: "a@b.c", password: "wrong")
            }

            #expect(!store.isAuthenticated)
            #expect(!store.isLoading)
            #expect(tokens.loadTokens() == nil)
        }

        @Test("Logout clears the session and revokes the refresh token; a failed revoke is ignored",
              arguments: [204, 500])
        func logout(revokeStatus: Int) async throws {
            let server = StubServer { request, _ in
                switch request.url?.path {
                case Self.mePath: (200, Self.userJSON)
                case Self.logoutPath: (revokeStatus, Data())
                default: (200, Self.loginTokens)
                }
            }
            let tokens = InMemoryTokenStore()
            let client = server.makeClient(tokenStore: tokens)
            let store = AuthStore(client: client, tokenStore: tokens)
            try await store.login(email: "a@b.c", password: "secret")

            await store.logout()

            #expect(!store.isAuthenticated)
            #expect(store.restoreError == nil)
            #expect(tokens.loadTokens() == nil)
            #expect(await client.accessToken == nil)
            let revoke = try #require(server.requests(to: Self.logoutPath).first)
            #expect(try revoke.decodedBody(as: RefreshRequest.self).refreshToken == "login-refresh")
        }

        @Test("Log out from the restore error screen: the kept session is cleared and revoked")
        func logoutAfterRestoreError() async throws {
            let server = StubServer { request, _ in
                request.url?.path == Self.logoutPath ? (204, Data()) : (503, Data())
            }
            let tokens = savedSession()
            let store = AuthStore(client: server.makeClient(tokenStore: tokens), tokenStore: tokens)
            await store.start()
            #expect(store.restoreError != nil)

            await store.logout()

            #expect(store.restoreError == nil)
            #expect(tokens.loadTokens() == nil)
            let revoke = try #require(server.requests(to: Self.logoutPath).first)
            #expect(try revoke.decodedBody(as: RefreshRequest.self).refreshToken == "saved-refresh")
        }

        // MARK: - Session expiry

        @Test("The server rejects the refresh token during use: back to the login screen")
        func sessionExpiresDuringUse() async throws {
            let loggedIn = Locked(false)
            let server = StubServer { request, _ in
                switch request.url?.path {
                case "/api/auth/login": return (200, Self.loginTokens)
                case Self.mePath where !loggedIn.value: return (200, Self.userJSON)
                default: return (401, Data()) // accounts, then the refresh
                }
            }
            let tokens = InMemoryTokenStore()
            let client = server.makeClient(tokenStore: tokens)
            let store = AuthStore(client: client, tokenStore: tokens)
            await store.start()
            try await store.login(email: "a@b.c", password: "secret")
            loggedIn.value = true

            await #expect(throws: APIClientError.self) {
                _ = try await AccountsAPI.list(client: client)
            }

            #expect(!store.isAuthenticated)
            #expect(tokens.loadTokens() == nil)
        }

        @Test("An expiry of another session (the client's session was replaced) leaves this one logged in")
        func staleExpiryIgnored() async throws {
            let server = StubServer { request, _ in
                switch request.url?.path {
                case "/api/auth/login": (200, Self.loginTokens)
                case Self.mePath: (200, Self.userJSON)
                default: (401, Data())
                }
            }
            let tokens = InMemoryTokenStore()
            let client = server.makeClient(tokenStore: tokens)
            let store = AuthStore(client: client, tokenStore: tokens)
            await store.start()
            try await store.login(email: "a@b.c", password: "secret")
            // A session this store didn't start; its expiry must not log this store out.
            await client.setTokens(access: "other-access", refresh: "other-refresh")

            await #expect(throws: APIClientError.self) {
                _ = try await AccountsAPI.list(client: client)
            }

            #expect(store.isAuthenticated)
        }
    }
}
