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

    @Test("An AuthStore that doesn't restore is idle and logged out")
    @MainActor
    func storeWithoutRestore() {
        let store = AuthStore(restoresSession: false)
        #expect(!store.isRestoring)
        #expect(store.currentUser == nil)
        #expect(store.restoreError == nil)
    }
}
