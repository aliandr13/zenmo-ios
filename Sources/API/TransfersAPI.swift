import Foundation

/// Transfers between two of the user's accounts (ZEN-054): each is two transaction rows (legs) sharing `transferId`.
enum TransfersAPI {
    static func create(_ request: TransferRequest, client: APIClient = .shared) async throws -> TransferResponse {
        try await client.post("/api/transfers", body: request)
    }

    /// Updates both sides; 409 if one of its accounts was deleted (then it can only be deleted).
    static func update(
        id: String, _ request: TransferRequest, client: APIClient = .shared
    ) async throws -> TransferResponse {
        try await client.put("/api/transfers/\(id)", body: request)
    }

    /// Deletes both sides of the transfer.
    static func delete(id: String, client: APIClient = .shared) async throws {
        try await client.delete("/api/transfers/\(id)")
    }
}
