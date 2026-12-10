import Foundation

enum TransactionsAPI {
    static func list(
        accountId: String?, page: Int, size: Int, client: APIClient = .shared
    ) async throws -> PageTxnResponse {
        var query = "page=\(page)&size=\(size)"
        if let accountId, !accountId.isEmpty {
            query += "&accountId=\(accountId)"
        }
        return try await client.get("/api/transactions?\(query)")
    }

    static func create(_ request: TxnRequest, client: APIClient = .shared) async throws -> TxnResponse {
        try await client.post("/api/transactions", body: request)
    }

    /// Not for a transfer leg (409): use `TransfersAPI.update`.
    static func update(id: String, _ request: TxnRequest, client: APIClient = .shared) async throws -> TxnResponse {
        try await client.put("/api/transactions/\(id)", body: request)
    }

    static func delete(id: String, client: APIClient = .shared) async throws {
        try await client.delete("/api/transactions/\(id)")
    }
}
