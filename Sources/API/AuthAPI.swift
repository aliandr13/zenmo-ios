import Foundation

enum AuthAPI {
    static func login(email: String, password: String, client: APIClient = .shared) async throws -> TokensResponse {
        try await client.postPublic(
            "/api/auth/login",
            body: LoginRequest(email: email, password: password)
        )
    }

    static func register(email: String, password: String, client: APIClient = .shared) async throws -> TokensResponse {
        try await client.postPublic(
            "/api/auth/register",
            body: RegisterRequest(email: email, password: password)
        )
    }

    /// Revokes the refresh token on the server. Always 204, also for an unknown token.
    static func logout(refreshToken: String, client: APIClient = .shared) async throws {
        try await client.postPublicVoid(
            "/api/auth/logout",
            body: RefreshRequest(refreshToken: refreshToken)
        )
    }

    static func me(client: APIClient = .shared) async throws -> CurrentUser {
        try await client.get("/api/auth/me")
    }
}
