import Foundation
import Testing
@testable import ZenmoApp

/// The fixtures mirror the back end's JSON (`TransactionResponse`, `TransferResponse` records), including fields iOS
/// does not decode (`createdAt`): they must be ignored.
@Suite("API types: transactions and transfers")
struct TransactionTypesTests {
    private let decoder = JSONDecoder()

    // MARK: - Transactions

    @Test("Page of transactions: posted and pending rows, a transfer leg")
    func transactionPage() throws {
        let page = try decoder.decode(PageTxnResponse.self, from: json("""
            {
              "content": [
                {
                  "id": "t1", "accountId": "a1", "categoryId": "c1",
                  "transactionDate": "2026-12-01", "postDate": "2026-12-03",
                  "amount": -19.99, "currency": "USD", "description": "Lunch", "merchant": "Cafe",
                  "status": "POSTED", "createdAt": "2026-12-01T12:00:00Z",
                  "transferId": null, "counterpartAccountId": null
                },
                {
                  "id": "t2", "accountId": "a1", "categoryId": null,
                  "transactionDate": "2026-12-08", "postDate": null,
                  "amount": 250, "currency": "USD", "description": null, "merchant": null,
                  "status": "PENDING", "createdAt": "2026-12-08T09:30:00Z",
                  "transferId": "x1", "counterpartAccountId": "a2"
                }
              ],
              "totalElements": 42, "totalPages": 3, "number": 0, "last": false,
              "size": 20, "first": true, "empty": false
            }
            """))

        #expect(page.totalElements == 42)
        #expect(page.totalPages == 3)
        #expect(page.number == 0)
        #expect(page.last == false)
        #expect(page.content.count == 2)

        let posted = page.content[0]
        #expect(posted.status == .posted)
        #expect(posted.categoryId == "c1")
        #expect(posted.transactionDate == "2026-12-01")
        #expect(posted.postDate == "2026-12-03")
        #expect(posted.amount == Decimal(string: "-19.99"))
        #expect(posted.description == "Lunch")
        #expect(posted.merchant == "Cafe")
        #expect(posted.transferId == nil)
        #expect(posted.counterpartAccountId == nil)
        #expect(!posted.isTransfer)

        let pending = page.content[1]
        #expect(pending.status == .pending)
        #expect(pending.categoryId == nil)
        #expect(pending.postDate == nil)
        #expect(pending.amount == 250)
        #expect(pending.description == nil)
        #expect(pending.merchant == nil)
        #expect(pending.transferId == "x1")
        #expect(pending.counterpartAccountId == "a2")
        #expect(pending.isTransfer)
    }

    @Test("Transaction without the transfer fields (older back end) decodes as a plain transaction")
    func transactionWithoutTransferFields() throws {
        let txn = try decoder.decode(TxnResponse.self, from: json("""
            {
              "id": "t1", "accountId": "a1", "transactionDate": "2026-12-01",
              "amount": -5, "currency": "USD", "status": "PENDING"
            }
            """))

        #expect(txn.transferId == nil)
        #expect(!txn.isTransfer)
    }

    @Test("Transaction request encodes a date-only string, an exact amount and omits nil fields")
    func transactionRequestEncoding() throws {
        let request = TxnRequest(
            accountId: "a1", categoryId: nil, transactionDate: "2026-12-09", postDate: nil,
            amount: try #require(Decimal(string: "-12.34")), currency: "USD",
            description: "Coffee", merchant: nil, status: .pending
        )

        let data = try JSONEncoder().encode(request)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(Set(object.keys) == ["accountId", "transactionDate", "amount", "currency", "description", "status"])
        #expect(object["transactionDate"] as? String == "2026-12-09")
        #expect(object["status"] as? String == "PENDING")
        #expect(try #require(String(bytes: data, encoding: .utf8)).contains("\"amount\":-12.34"))
    }

    @Test("Transaction request sends billId when set (#38)")
    func transactionRequestEncodesBill() throws {
        let request = TxnRequest(
            accountId: "a1", categoryId: nil, transactionDate: "2026-12-09", postDate: nil,
            amount: -45, currency: "USD", description: nil, merchant: nil, status: .pending, billId: "b1"
        )

        let object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])

        #expect(object["billId"] as? String == "b1")
    }

    // MARK: - Transfers

    @Test("Transfer request: positive exact amount; Pending leaves out postDate, nil description left out")
    func transferRequestEncoding() throws {
        let request = TransferRequest(
            fromAccountId: "a1", toAccountId: "a2", amount: try #require(Decimal(string: "100.10")),
            transactionDate: "2026-12-09", postDate: nil, description: nil, status: .pending
        )

        let data = try JSONEncoder().encode(request)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(Set(object.keys) == ["fromAccountId", "toAccountId", "amount", "transactionDate", "status"])
        #expect(object["fromAccountId"] as? String == "a1")
        #expect(object["toAccountId"] as? String == "a2")
        #expect(object["status"] as? String == "PENDING")
        #expect(try #require(String(bytes: data, encoding: .utf8)).contains("\"amount\":100.1"))
    }

    @Test("Transfer request: Posted sends the posted date")
    func transferRequestPosted() throws {
        let request = TransferRequest(
            fromAccountId: "a1", toAccountId: "a2", amount: 5, transactionDate: "2026-12-09",
            postDate: "2026-12-10", description: "Card payment", status: .posted
        )

        let object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        )

        #expect(object["postDate"] as? String == "2026-12-10")
        #expect(object["description"] as? String == "Card payment")
        #expect(object["status"] as? String == "POSTED")
    }

    @Test("Transfer response: a side whose account was deleted is null")
    func transferResponse() throws {
        let transfer = try decoder.decode(TransferResponse.self, from: json("""
            {
              "id": "x1", "fromAccountId": "a1", "toAccountId": null,
              "outTransactionId": "t1", "inTransactionId": null,
              "amount": 42.5, "currency": "USD", "transactionDate": "2026-12-09", "postDate": null,
              "description": null, "status": "PENDING", "createdAt": "2026-12-09T10:00:00Z"
            }
            """))

        #expect(transfer.fromAccountId == "a1")
        #expect(transfer.toAccountId == nil)
        #expect(transfer.inTransactionId == nil)
        #expect(transfer.amount == Decimal(string: "42.5"))
        #expect(transfer.status == .pending)
    }
}
