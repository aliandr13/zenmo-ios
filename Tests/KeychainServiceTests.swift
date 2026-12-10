import Foundation
import Testing
@testable import ZenmoApp

/// Whether this build may use the Keychain (an unsigned one may not).
private let keychainAvailable: Bool = {
    let probe = KeychainService(keyPrefix: "com.zenmo.tests.probe")
    probe.saveTokens(access: "a", refresh: "r")
    defer { probe.clearTokens() }
    return probe.loadTokens() != nil
}()

/// The real Keychain, under item names of its own (`keyPrefix`), so the app's saved session is never touched.
///
/// An unsigned build (`CODE_SIGNING_ALLOWED=NO`, as on CI) may have no Keychain access (`errSecMissingEntitlement`), so
/// the suite checks at run time and runs only where the Keychain works (locally unsigned it doesn't; from Xcode, which
/// signs simulator builds to run locally, it does). Since it may be skipped on CI, the coverage gate leaves
/// `KeychainService.swift` out.
@Suite("Keychain token store", .enabled(if: keychainAvailable))
struct KeychainServiceTests {
    @Test("Tokens round-trip, are overwritten, and are cleared")
    func roundTrip() {
        let keychain = KeychainService(keyPrefix: "com.zenmo.tests.\(UUID().uuidString)")
        defer { keychain.clearTokens() }
        #expect(keychain.loadTokens() == nil)

        keychain.saveTokens(access: "a1", refresh: "r1")
        #expect(keychain.loadTokens()?.access == "a1")
        #expect(keychain.loadTokens()?.refresh == "r1")

        keychain.saveTokens(access: "a2", refresh: "r2")
        #expect(keychain.loadTokens()?.access == "a2")
        #expect(keychain.loadTokens()?.refresh == "r2")

        keychain.clearTokens()
        #expect(keychain.loadTokens() == nil)
    }

    @Test("A store with another prefix doesn't see the tokens")
    func prefixesAreSeparate() {
        let first = KeychainService(keyPrefix: "com.zenmo.tests.\(UUID().uuidString)")
        let second = KeychainService(keyPrefix: "com.zenmo.tests.\(UUID().uuidString)")
        defer { first.clearTokens() }

        first.saveTokens(access: "a", refresh: "r")

        #expect(second.loadTokens() == nil)
    }
}
