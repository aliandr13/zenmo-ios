import SwiftUI

@main
struct ZenmoApp: App {
    /// True when the app only hosts the unit tests (TEST_HOST). Then it neither restores the saved session nor shows
    /// any UI, so a test run sends no real requests and doesn't restore the dev session (the tests themselves still
    /// write to the simulator's Keychain, see ZEN-073). `nonisolated`: a constant set at launch, safe from any thread.
    nonisolated static let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    @StateObject private var auth = AuthStore(restoresSession: !ZenmoApp.isHostingTests)

    var body: some Scene {
        WindowGroup {
            if Self.isHostingTests {
                Color.clear
            } else {
                RootView()
                    .environmentObject(auth)
            }
        }
    }
}
