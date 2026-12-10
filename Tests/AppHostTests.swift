import Foundation
import Testing
@testable import ZenmoApp

/// The tests run inside the app (TEST_HOST): the app must notice it, so it doesn't restore the saved session and call
/// the real API alongside the tests.
@Suite("App host")
struct AppHostTests {
    @Test("The app detects that it is hosting the tests")
    func detectsTestRun() {
        #expect(ZenmoApp.isHostingTests)
    }
}

extension UsesStubServer {
    @Suite("App host: AuthStore before start")
    @MainActor
    struct AuthStoreNotStartedTests {
        /// The app never starts its store while hosting the tests. A store must therefore do nothing on its own: no
        /// restore, no requests, no auth-failure handler, even with a saved session to restore.
        @Test("A store that isn't started sends no request and registers no handler")
        func idleUntilStarted() async throws {
            let server = StubServer { _, _ in (200, json(#"{"userId": "u1", "email": "a@b.c"}"#)) }
            let tokens = InMemoryTokenStore(access: "saved-access", refresh: "saved-refresh")
            let client = server.makeClient(tokenStore: tokens)

            let store = AuthStore(client: client, tokenStore: tokens)
            // Room for anything the initializer might have started in the background.
            try await Task.sleep(for: .milliseconds(200))

            #expect(server.requests.isEmpty)
            #expect(await !client.hasAuthFailureHandler)
            #expect(await client.accessToken == nil)
            #expect(store.currentUser == nil)
            #expect(store.restoreError == nil)
            #expect(tokens.loadTokens()?.refresh == "saved-refresh")
        }
    }
}
