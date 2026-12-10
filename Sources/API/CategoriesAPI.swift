import Foundation

enum CategoriesAPI {
    static func list(client: APIClient = .shared) async throws -> [CategoryResponse] {
        try await client.get("/api/categories")
    }
}
