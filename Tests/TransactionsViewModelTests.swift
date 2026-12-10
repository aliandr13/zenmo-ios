import Foundation
import Testing
@testable import ZenmoApp

/// JSON of a transaction row as the back end sends it.
func txnJSON(_ id: String, account: String = "a1", amount: String = "-10", transfer: String? = nil,
             counterpart: String? = nil) -> String {
    let transferFields = transfer.map { #", "transferId": "\#($0)""# } ?? ""
    let counterpartField = counterpart.map { #", "counterpartAccountId": "\#($0)""# } ?? ""
    return """
        {"id": "\(id)", "accountId": "\(account)", "transactionDate": "2026-12-05", "amount": \(amount), \
        "currency": "USD", "status": "POSTED"\(transferFields)\(counterpartField)}
        """
}

/// JSON of one page of transactions.
func pageJSON(_ rows: [String], number: Int = 0, last: Bool = true) -> Data {
    json("""
        {"content": [\(rows.joined(separator: ","))], "totalElements": \(rows.count), "totalPages": 1, \
        "number": \(number), "last": \(last)}
        """)
}

let accountsJSON = json("""
    [{"id": "s1", "name": "Zeta", "type": "SAVINGS", "currency": "USD", "currentBalance": 0, "archived": false},
     {"id": "a1", "name": "Main", "type": "CHECKING", "currency": "USD", "currentBalance": 0, "archived": false},
     {"id": "c1", "name": "AmEx", "type": "CREDIT", "currency": "USD", "currentBalance": -200,
      "creditLimit": 1000, "archived": false}]
    """)

extension UsesStubServer {
    @Suite("Transactions view model")
    @MainActor
    struct TransactionsViewModelTests {
        nonisolated private static let transferJSON = json("""
            {"id": "tr1", "fromAccountId": "a1", "toAccountId": "c1", "amount": 50, "currency": "USD",
             "transactionDate": "2026-12-05", "status": "POSTED"}
            """)

        /// Answers every endpoint the view model uses; `page` answers the transaction list by page number.
        private static func server(
            accountsStatus: Int = 200,
            page: @escaping @Sendable (Int) -> (Int, Data) = { _ in (200, pageJSON([txnJSON("t1")])) }
        ) -> StubServer {
            StubServer { request, _ in
                let path = request.url?.path ?? ""
                switch (request.httpMethod ?? "GET", path) {
                case ("GET", "/api/accounts"):
                    return (accountsStatus, accountsStatus == 200 ? accountsJSON : Data())
                case ("GET", "/api/categories"):
                    return (200, json(#"[{"id": "cat1", "name": "Food"}]"#))
                case ("GET", "/api/transactions"):
                    let query = request.url?.query ?? ""
                    let number = query.contains("page=1") ? 1 : 0
                    return page(number)
                case ("DELETE", _):
                    return (204, Data())
                case (_, let path) where path.hasPrefix("/api/transfers"):
                    return (200, Self.transferJSON)
                default:
                    return (200, json(txnJSON("t-new")))
                }
            }
        }

        // MARK: - Loading

        @Test("Initial load: accounts in picker order, categories, first page")
        func loadInitial() async {
            let server = Self.server()
            let model = TransactionsViewModel(client: server.makeClient())

            await model.loadInitial()

            #expect(model.accounts.map(\.id) == ["c1", "a1", "s1"])
            #expect(model.categories.map(\.name) == ["Food"])
            #expect(model.transactions.map(\.id) == ["t1"])
            #expect(!model.isLoading)
            #expect(model.errorMessage == nil)
            #expect(server.calls.contains("GET /api/transactions?page=0&size=20"))
            #expect(model.accountName(for: "c1") == "AmEx - Credit")
            #expect(model.accountName(for: "gone") == "Unknown account")
            #expect(model.categoryName(for: "cat1") == "Food")
            #expect(model.categoryName(for: nil) == nil)
            #expect(model.categoryName(for: "gone") == nil)
        }

        @Test("Accounts that fail to load don't stop the transactions from loading")
        func accountsFailureIsBestEffort() async {
            let model = TransactionsViewModel(client: Self.server(accountsStatus: 500).makeClient())

            await model.loadInitial()

            #expect(model.accounts.isEmpty)
            #expect(model.transactions.map(\.id) == ["t1"])
            #expect(model.errorMessage == nil)
        }

        @Test("Filtering by an account sends its id; a failed reload shows the error")
        func reloadFiltered() async {
            let failing = Locked(false)
            let server = Self.server { _ in
                failing.value ? (500, json(#"{"message": "Boom"}"#)) : (200, pageJSON([txnJSON("t2")]))
            }
            let model = TransactionsViewModel(client: server.makeClient())
            model.selectedAccountId = "a1"

            await model.reload()

            #expect(server.calls == ["GET /api/transactions?page=0&size=20&accountId=a1"])
            #expect(model.transactions.map(\.id) == ["t2"])

            failing.value = true
            await model.reload()

            #expect(model.errorMessage == "Boom")
            #expect(model.transactions.map(\.id) == ["t2"])
        }

        @Test("The next page loads only when the last row appears and more pages exist")
        func loadMore() async throws {
            let server = Self.server { number in
                number == 0 ? (200, pageJSON([txnJSON("t1"), txnJSON("t2")], last: false))
                            : (200, pageJSON([txnJSON("t3")], number: 1, last: true))
            }
            let model = TransactionsViewModel(client: server.makeClient())
            await model.reload()
            let first = try #require(model.transactions.first)

            await model.loadMoreIfNeeded(currentItem: first) // not the last row
            #expect(model.transactions.count == 2)

            await model.loadMoreIfNeeded(currentItem: try #require(model.transactions.last))
            #expect(model.transactions.map(\.id) == ["t1", "t2", "t3"])
            #expect(!model.isLoadingMore)

            await model.loadMoreIfNeeded(currentItem: try #require(model.transactions.last)) // last page reached
            #expect(server.calls == ["GET /api/transactions?page=0&size=20", "GET /api/transactions?page=1&size=20"])
        }

        @Test("A failed next page shows the error and keeps the rows")
        func loadMoreFailure() async throws {
            let server = Self.server { number in
                number == 0 ? (200, pageJSON([txnJSON("t1")], last: false)) : (503, Data())
            }
            let model = TransactionsViewModel(client: server.makeClient())
            await model.reload()

            await model.loadMoreIfNeeded(currentItem: try #require(model.transactions.last))

            #expect(model.errorMessage == "Request failed (503)")
            #expect(model.transactions.map(\.id) == ["t1"])
            #expect(!model.isLoadingMore)
        }

        // MARK: - Delete

        @Test("Deleting a transfer leg deletes the transfer and removes both legs")
        func deleteTransferLeg() async throws {
            let rows = [txnJSON("out", amount: "-50", transfer: "tr1", counterpart: "c1"),
                        txnJSON("in", account: "c1", amount: "50", transfer: "tr1", counterpart: "a1"),
                        txnJSON("t1")]
            let server = Self.server { _ in (200, pageJSON(rows)) }
            let model = TransactionsViewModel(client: server.makeClient())
            await model.loadInitial()
            #expect(model.transferLabel(for: model.transactions[0]) == "To AmEx - Credit")
            #expect(model.transferLabel(for: model.transactions[2]) == nil)

            await model.delete(model.transactions[1])

            #expect(server.calls.last == "DELETE /api/transfers/tr1")
            #expect(model.transactions.map(\.id) == ["t1"])
        }

        @Test("Deleting a plain transaction uses the transaction endpoint")
        func deletePlain() async throws {
            let server = Self.server { _ in (200, pageJSON([txnJSON("t1"), txnJSON("t2")])) }
            let model = TransactionsViewModel(client: server.makeClient())
            await model.reload()

            await model.delete(model.transactions[0])

            #expect(server.calls.last == "DELETE /api/transactions/t1")
            #expect(model.transactions.map(\.id) == ["t2"])
        }

        @Test("A failed delete shows the error and keeps the row")
        func deleteFailure() async throws {
            let server = StubServer { request, _ in
                request.httpMethod == "DELETE" ? (409, json(#"{"message": "Conflict"}"#))
                                               : (200, pageJSON([txnJSON("t1")]))
            }
            let model = TransactionsViewModel(client: server.makeClient())
            await model.reload()

            await model.delete(model.transactions[0])

            #expect(model.errorMessage == "Conflict")
            #expect(model.transactions.map(\.id) == ["t1"])
        }

        // MARK: - Save

        @Test("A new expense is posted with a negative amount; its type becomes the next form's default")
        func saveNewTransaction() async throws {
            let server = Self.server()
            let model = TransactionsViewModel(client: server.makeClient())
            var values = TxnFormValues(kind: .income, accountId: "a1")
            values.categoryId = "cat1"
            values.kind = .expense

            try await model.save(values, magnitude: 12.5, currency: "USD", editing: nil)

            let sent = try #require(server.requests(to: "/api/transactions").first)
            #expect(sent.method == "POST")
            let body = try sent.decodedBody(as: TxnRequest.self)
            #expect(body.amount == -12.5)
            #expect(body.currency == "USD")
            #expect(body.categoryId == "cat1")
            #expect(model.lastAddedKind == .expense)
        }

        @Test("Editing a transaction updates it and keeps the next form's default")
        func saveEditedTransaction() async throws {
            let server = Self.server()
            let model = TransactionsViewModel(client: server.makeClient())
            let editing = try JSONDecoder().decode(TxnResponse.self, from: json(txnJSON("t1", amount: "30")))
            let values = TxnFormValues(editing: editing)

            try await model.save(values, magnitude: 30, currency: "USD", editing: editing)

            #expect(server.calls == ["PUT /api/transactions/t1"])
            #expect(try server.requests[0].decodedBody(as: TxnRequest.self).amount == 30)
            #expect(model.lastAddedKind == .expense)
        }

        @Test("A new transfer is created; an edited leg updates its transfer")
        func saveTransfer() async throws {
            let server = Self.server()
            let model = TransactionsViewModel(client: server.makeClient())
            var values = TxnFormValues(kind: .transfer, accountId: "a1")
            values.toAccountId = "c1"

            try await model.save(values, magnitude: 50, currency: "USD", editing: nil)
            #expect(model.lastAddedKind == .transfer)

            let leg = try JSONDecoder().decode(TxnResponse.self, from: json(
                txnJSON("out", amount: "-50", transfer: "tr1", counterpart: "c1")))
            try await model.save(TxnFormValues(editing: leg), magnitude: 60, currency: "USD", editing: leg)

            #expect(server.calls == ["POST /api/transfers", "PUT /api/transfers/tr1"])
            let created = try server.requests[0].decodedBody(as: TransferRequest.self)
            #expect(created.fromAccountId == "a1")
            #expect(created.toAccountId == "c1")
            #expect(created.amount == 50)
            #expect(try server.requests[1].decodedBody(as: TransferRequest.self).amount == 60)
        }
    }
}
