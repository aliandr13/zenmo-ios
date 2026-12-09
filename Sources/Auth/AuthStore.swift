import Foundation

@MainActor
final class AuthStore: ObservableObject {
    @Published var currentUser: CurrentUser?
    @Published var isLoading = false
    @Published var isRestoring = true

    var isAuthenticated: Bool { currentUser != nil }

    init() {
        Task { [weak self] in
            await APIClient.shared.setAuthFailureHandler { [weak self] in
                await self?.sessionExpired()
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
        currentUser = nil
        if let refresh {
            try? await AuthAPI.logout(refreshToken: refresh)
        }
    }

    // MARK: - Private

    private func tryRestoreSession() async {
        defer { isRestoring = false }
        guard let (access, refresh) = KeychainService.loadTokens() else { return }
        await APIClient.shared.setTokens(access: access, refresh: refresh)
        // A rejected refresh token already cleared the tokens (APIClient). On a network error keep them, so the
        // next launch can restore the session.
        currentUser = try? await AuthAPI.me()
    }

    /// The server rejected the refresh token: show the login screen.
    private func sessionExpired() {
        currentUser = nil
    }

    private func storeTokens(_ tokens: TokensResponse) async {
        await APIClient.shared.setTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
        KeychainService.saveTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
    }
}
