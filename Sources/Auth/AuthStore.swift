import Foundation

@MainActor
final class AuthStore: ObservableObject {
    @Published var currentUser: CurrentUser?
    @Published var isLoading = false
    @Published var isRestoring = true
    /// Set when the saved session could not be checked at launch for any reason other than a rejected session
    /// (offline, 5xx, 408/429, a captive portal's HTML page...). The tokens are kept, and the user can retry or log
    /// out.
    @Published var restoreError: String?

    var isAuthenticated: Bool { currentUser != nil }

    /// The `APIClient` generation of this store's session; an expiry of any other generation is ignored.
    private var sessionGeneration: Int?

    /// - Parameter restoresSession: false skips loading the saved session at launch (and registering the auth-failure
    ///   handler): used when the app only hosts the unit tests.
    init(restoresSession: Bool = true) {
        guard restoresSession else {
            isRestoring = false
            return
        }
        Task { [weak self] in
            await APIClient.shared.setAuthFailureHandler { [weak self] expired in
                await self?.sessionExpired(generation: expired)
            }
            await self?.tryRestoreSession()
        }
    }

    func login(email: String, password: String) async throws {
        isLoading = true
        defer { isLoading = false }
        let tokens = try await AuthAPI.login(email: email, password: password)
        await storeTokens(tokens)
        currentUser = try await AuthAPI.me()
    }

    func register(email: String, password: String) async throws {
        isLoading = true
        defer { isLoading = false }
        let tokens = try await AuthAPI.register(email: email, password: password)
        await storeTokens(tokens)
        currentUser = try await AuthAPI.me()
    }

    /// Clears the session locally first (the UI returns to login at once), then revokes the refresh token on the
    /// server. Errors are ignored: the token then just expires on its own.
    func logout() async {
        let refresh = await APIClient.shared.endSession()
        sessionGeneration = nil
        currentUser = nil
        restoreError = nil
        if let refresh {
            try? await AuthAPI.logout(refreshToken: refresh)
        }
    }

    /// Tries again to load the user of the saved session after `restoreError`.
    func retryRestore() async {
        isRestoring = true
        defer { isRestoring = false }
        await loadRestoredUser()
    }

    // MARK: - Private

    private func tryRestoreSession() async {
        defer { isRestoring = false }
        guard let (access, refresh) = KeychainService.loadTokens() else { return }
        sessionGeneration = await APIClient.shared.setTokens(access: access, refresh: refresh)
        await loadRestoredUser()
    }

    private func loadRestoredUser() async {
        restoreError = nil
        do {
            currentUser = try await AuthAPI.me()
        } catch APIClientError.unauthorized {
            // The session is rejected. Usually APIClient already cleared the tokens (refresh token rejected), but a
            // 401 can also follow a successful refresh: log out so the tokens are cleared and revoked either way.
            await logout()
        } catch {
            // Anything else may be temporary or not ours (offline, 5xx, 429, a captive portal answering with HTML):
            // keep the session and let the user retry or log out.
            restoreError = error.localizedDescription
        }
    }

    /// The server rejected the refresh token of session `generation`: show the login screen, unless a newer session
    /// (a login that finished meanwhile) has replaced it.
    private func sessionExpired(generation: Int) {
        guard generation == sessionGeneration else { return }
        sessionGeneration = nil
        currentUser = nil
        restoreError = nil
    }

    private func storeTokens(_ tokens: TokensResponse) async {
        sessionGeneration = await APIClient.shared.setTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
        KeychainService.saveTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
    }
}
