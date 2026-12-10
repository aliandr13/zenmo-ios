import Foundation

/// Transfers between two of the user's accounts (ZEN-054): each is two transaction rows (legs) sharing `transferId`.
enum TransfersAPI {
    static func create(_ request: TransferRequest) async throws -> TransferResponse {
        try await APIClient.shared.post("/api/transfers", body: request)
    }

    /// Deletes both sides of the transfer.
    static func delete(id: String) async throws {
        try await APIClient.shared.delete("/api/transfers/\(id)")
    }
}
