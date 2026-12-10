import Foundation
import Testing
@testable import ZenmoApp

extension UsesStubServer {
    /// Each endpoint wrapper sends the method and path the back end expects.
    @Suite("API endpoints")
    struct EndpointsTests {
        /// A fresh server per test: it records the requests, and is the current stub from its creation on.
        private static func makeServer() -> StubServer {
            StubServer { request, _ in respond(to: request) }
        }

        private static func respond(to request: URLRequest) -> (status: Int, body: Data) {
            switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
            case ("DELETE", _), (_, "/api/auth/logout"):
                (204, Data())
            case (_, "/api/auth/me"):
                (200, json(#"{"userId": "u1", "email": "a@b.c"}"#))
            case (_, let path) where path.hasPrefix("/api/auth/"):
                (200, json(#"{"accessToken": "acc", "refreshToken": "ref"}"#))
            case (_, "/api/accounts"), (_, "/api/categories"):
                (200, json("[]"))
            case ("GET", "/api/transactions"):
                (200, pageJSON([]))
            case (_, let path) where path.hasPrefix("/api/transfers"):
                (200, json("""
                    {"id": "tr1", "amount": 5, "currency": "USD", "transactionDate": "2026-12-05", "status": "POSTED"}
                    """))
            default:
                (200, json(txnJSON("t1")))
            }
        }

        @Test("Auth endpoints")
        func auth() async throws {
            let server = Self.makeServer()
            let client = server.makeClient()

            _ = try await AuthAPI.login(email: "a@b.c", password: "p", client: client)
            _ = try await AuthAPI.register(email: "a@b.c", password: "p", client: client)
            _ = try await AuthAPI.me(client: client)
            try await AuthAPI.logout(refreshToken: "ref", client: client)

            #expect(server.calls == [
                "POST /api/auth/login", "POST /api/auth/register", "GET /api/auth/me", "POST /api/auth/logout",
            ])
        }

        @Test("Accounts, categories, transactions and transfers")
        func data() async throws {
            let server = Self.makeServer()
            let client = server.makeClient()
            let txn = TxnFormValues(kind: .expense, accountId: "a1").transactionRequest(magnitude: 5, currency: "USD")
            let transfer = TxnFormValues(kind: .transfer, accountId: "a1").transferRequest(amount: 5)

            _ = try await AccountsAPI.list(client: client)
            _ = try await CategoriesAPI.list(client: client)
            _ = try await TransactionsAPI.list(accountId: "", page: 2, size: 10, client: client)
            _ = try await TransactionsAPI.create(txn, client: client)
            _ = try await TransactionsAPI.update(id: "t1", txn, client: client)
            try await TransactionsAPI.delete(id: "t1", client: client)
            _ = try await TransfersAPI.create(transfer, client: client)
            _ = try await TransfersAPI.update(id: "tr1", transfer, client: client)
            try await TransfersAPI.delete(id: "tr1", client: client)

            #expect(server.calls == [
                "GET /api/accounts",
                "GET /api/categories",
                "GET /api/transactions?page=2&size=10", // an empty account id is no filter
                "POST /api/transactions",
                "PUT /api/transactions/t1",
                "DELETE /api/transactions/t1",
                "POST /api/transfers",
                "PUT /api/transfers/tr1",
                "DELETE /api/transfers/tr1",
            ])
        }
    }
}
