import Foundation

enum AccountsAPI {
    static func list(client: APIClient = .shared) async throws -> [AccountResponse] {
        try await client.get("/api/accounts")
    }
}
