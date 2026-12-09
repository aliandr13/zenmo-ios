import SwiftUI

@main
struct ZenmoApp: App {
    /// True when the app only hosts the unit tests (TEST_HOST). Then it neither restores the saved session nor shows
    /// any UI, so a test run sends no real requests and doesn't touch the dev session in the simulator's Keychain.
    static let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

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
