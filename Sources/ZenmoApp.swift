import SwiftUI

@main
struct ZenmoApp: App {
    /// True when the app only hosts the unit tests (TEST_HOST). Then it shows no UI and never starts the `AuthStore`,
    /// so a test run neither restores the dev session nor sends real requests. `nonisolated`: a constant set at
    /// launch, safe from any thread.
    nonisolated static let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    @StateObject private var auth = AuthStore(client: .shared, tokenStore: KeychainService())

    var body: some Scene {
        WindowGroup {
            if Self.isHostingTests {
                Color.clear
            } else {
                RootView()
                    .environmentObject(auth)
                    .task { await auth.start() }
            }
        }
    }
}
