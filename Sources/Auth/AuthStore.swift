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

    private let client: APIClient
    private let tokenStore: any TokenStore
    /// The registration and restore started by the first `start()`. The store owns it, so it outlives the view that
    /// called `start()`: closing that window (iPad) mid-restore doesn't cancel it.
    private var startTask: Task<Void, Never>?

    /// Does nothing until `start()`: the app starts it from its root view, and a test run (where the app only hosts the
    /// tests) never does, so it neither restores the saved session nor calls the real API.
    /// - Parameters:
    ///   - client: `APIClient.shared` in the app; a stubbed client in tests.
    ///   - tokenStore: the same store as the client's (the Keychain in the app), read at launch and written on login.
    init(client: APIClient, tokenStore: any TokenStore) {
        self.client = client
        self.tokenStore = tokenStore
    }

    /// Registers for session expiry and restores the saved session, once: a later call (another window) awaits the
    /// same work. Cancelling the caller (its view went away) doesn't cancel the restore.
    func start() async {
        let task = startTask ?? Task { [weak self] in
            await self?.registerAndRestore()
        }
        startTask = task
        await task.value
    }

    func login(email: String, password: String) async throws {
        isLoading = true
        defer { isLoading = false }
        let tokens = try await AuthAPI.login(email: email, password: password, client: client)
        await storeTokens(tokens)
        currentUser = try await AuthAPI.me(client: client)
    }

    func register(email: String, password: String) async throws {
        isLoading = true
        defer { isLoading = false }
        let tokens = try await AuthAPI.register(email: email, password: password, client: client)
        await storeTokens(tokens)
        currentUser = try await AuthAPI.me(client: client)
    }

    /// Clears the session locally first (the UI returns to login at once), then revokes the refresh token on the
    /// server. Errors are ignored: the token then just expires on its own.
    func logout() async {
        let refresh = await client.endSession()
        sessionGeneration = nil
        currentUser = nil
        restoreError = nil
        if let refresh {
            try? await AuthAPI.logout(refreshToken: refresh, client: client)
        }
    }

    /// Tries again to load the user of the saved session after `restoreError`.
    func retryRestore() async {
        isRestoring = true
        defer { isRestoring = false }
        await loadRestoredUser()
    }

    // MARK: - Private

    private func registerAndRestore() async {
        await client.setAuthFailureHandler { [weak self] expired in
            await self?.sessionExpired(generation: expired)
        }
        await tryRestoreSession()
    }

    private func tryRestoreSession() async {
        defer { isRestoring = false }
        guard let (access, refresh) = tokenStore.loadTokens() else { return }
        sessionGeneration = await client.setTokens(access: access, refresh: refresh)
        await loadRestoredUser()
    }

    private func loadRestoredUser() async {
        restoreError = nil
        do {
            currentUser = try await AuthAPI.me(client: client)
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
        sessionGeneration = await client.setTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
        tokenStore.saveTokens(access: tokens.accessToken, refresh: tokens.refreshToken)
    }
}
