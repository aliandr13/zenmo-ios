import Foundation
import Testing
@testable import ZenmoApp

/// Prefilling the transaction form from an existing row (ZEN-077), like the web's `txnToForm`.
@Suite("Transaction form: values for editing a row")
struct TxnFormValuesTests {
    private let decoder = JSONDecoder()

    private func day(_ text: String) throws -> Date {
        try #require(DateOnlyFormatter.date(from: text))
    }

    private func txn(_ fields: String) throws -> TxnResponse {
        try decoder.decode(TxnResponse.self, from: json("""
            {"id": "t1", "accountId": "a1", "currency": "USD", "transactionDate": "2026-12-05", \(fields)}
            """))
    }

    @Test("Dates are local calendar days: yyyy-MM-dd survives the round trip; other text is rejected")
    func dateRoundTrip() throws {
        #expect(DateOnlyFormatter.string(from: try day("2026-12-31")) == "2026-12-31")
        #expect(DateOnlyFormatter.string(from: try day("2026-03-08")) == "2026-03-08")
        #expect(DateOnlyFormatter.date(from: "12/05/2026") == nil)
    }

    @Test("Expense: type from the sign, amount shown positive, every field copied")
    func expense() throws {
        let values = TxnFormValues(editing: try txn("""
            "amount": -19.99, "categoryId": "c1", "description": "Lunch", "merchant": "Cafe",
            "status": "POSTED", "postDate": "2026-12-07"
            """), today: try day("2026-12-10"))

        #expect(values.kind == .expense)
        #expect(values.amountText == "19.99")
        #expect(values.accountId == "a1")
        #expect(values.toAccountId.isEmpty)
        #expect(values.categoryId == "c1")
        #expect(values.description == "Lunch")
        #expect(values.merchant == "Cafe")
        #expect(values.status == .posted)
        #expect(DateOnlyFormatter.string(from: values.transactionDate) == "2026-12-05")
        #expect(DateOnlyFormatter.string(from: values.postDate) == "2026-12-07")
    }

    @Test("Income: positive amount, missing optional fields become empty")
    func income() throws {
        let values = TxnFormValues(editing: try txn(#""amount": 250, "status": "POSTED", "postDate": "2026-12-05""#))

        #expect(values.kind == .income)
        #expect(values.amountText == "250")
        #expect(values.categoryId.isEmpty)
        #expect(values.description.isEmpty)
        #expect(values.merchant.isEmpty)
    }

    @Test("Transfer: From is the outgoing side's account, To the incoming one's, whichever leg is opened",
          arguments: [
            (#""accountId": "bank", "amount": -50, "counterpartAccountId": "card""#, "bank", "card"),
            (#""accountId": "card", "amount": 50, "counterpartAccountId": "bank""#, "bank", "card"),
          ])
    func transferLeg(fields: String, fromId: String, toId: String) throws {
        let leg = try decoder.decode(TxnResponse.self, from: json("""
            {"id": "t1", "currency": "USD", "transactionDate": "2026-12-05", "status": "PENDING",
             "transferId": "x1", "description": "Card payment", \(fields)}
            """))

        let values = TxnFormValues(editing: leg)

        #expect(values.kind == .transfer)
        #expect(values.accountId == fromId)
        #expect(values.toAccountId == toId)
        #expect(values.amountText == "50")
        #expect(values.description == "Card payment")
    }

    @Test("Transfer whose other account was deleted: that side is empty", arguments: [
        (Decimal(-50), "a1", ""),
        (Decimal(50), "", "a1"),
    ])
    func transferWithDeletedAccount(amount: Decimal, fromId: String, toId: String) throws {
        let values = TxnFormValues(editing: try txn("""
            "amount": \(amount), "status": "POSTED", "transferId": "x1", "counterpartAccountId": null
            """))

        #expect(values.accountId == fromId)
        #expect(values.toAccountId == toId)
    }

    @Test("Posted row without a post date (before ZEN-025): the transaction date")
    func postedWithoutPostDate() throws {
        let values = TxnFormValues(editing: try txn(#""amount": -5, "status": "POSTED""#), today: try day("2026-12-10"))

        #expect(DateOnlyFormatter.string(from: values.postDate) == "2026-12-05")
    }

    @Test("Pending row: the post date is today (if marked posted), never before the transaction date", arguments: [
        ("2026-12-10", "2026-12-10"),
        ("2026-12-01", "2026-12-05"),
    ])
    func pendingPostDate(today: String, expected: String) throws {
        let values = TxnFormValues(editing: try txn(#""amount": -5, "status": "PENDING""#), today: try day(today))

        #expect(values.status == .pending)
        #expect(DateOnlyFormatter.string(from: values.postDate) == expected)
    }

    @Test("Form mode ids: one for adding, the row's id for editing")
    func modeIds() throws {
        #expect(TxnFormMode.add.id == "add")
        #expect(TxnFormMode.edit(try txn(#""amount": 1, "status": "POSTED""#)).id == "t1")
    }

    // MARK: - Validation and requests

    @Test("Validation: account, To account, then a positive amount")
    func validation() throws {
        var values = TxnFormValues(kind: .expense, accountId: "")
        #expect(values.validationError(currency: nil) == "Select an account")
        values.kind = .transfer
        #expect(values.validationError(currency: nil) == "Select the account to transfer from")
        values.accountId = "a1"
        #expect(values.validationError(currency: "USD") == "Select the account to transfer to")
        values.toAccountId = "a2"
        values.amountText = "abc"
        #expect(values.validationError(currency: "USD") == "Enter a valid amount")
        values.amountText = "-5"
        #expect(values.validationError(currency: "USD") == "Amount must be greater than 0")
        values.amountText = "5"
        #expect(values.validationError(currency: "USD") == nil)
    }

    @Test("An edited expense saves negative with its fields; Pending sends no post date")
    func editedExpenseRequest() throws {
        var values = TxnFormValues(editing: try txn("""
            "amount": -19.99, "categoryId": "c1", "description": " Lunch ", "merchant": "Cafe",
            "status": "POSTED", "postDate": "2026-12-07"
            """))
        let posted = values.transactionRequest(magnitude: 25, currency: "USD")
        #expect(posted.amount == -25)
        #expect(posted.categoryId == "c1")
        #expect(posted.description == "Lunch")
        #expect(posted.postDate == "2026-12-07")
        #expect(posted.transactionDate == "2026-12-05")

        values.status = .pending
        values.kind = .income
        let pending = values.transactionRequest(magnitude: 25, currency: "USD")
        #expect(pending.amount == 25)
        #expect(pending.postDate == nil)
    }

    @Test("An edited transfer keeps From and To and sends a positive amount")
    func editedTransferRequest() throws {
        let leg = try decoder.decode(TxnResponse.self, from: json("""
            {"id": "t2", "accountId": "card", "currency": "USD", "transactionDate": "2026-12-05", "amount": 50,
             "status": "POSTED", "postDate": "2026-12-06", "transferId": "x1", "counterpartAccountId": "bank"}
            """))

        let request = TxnFormValues(editing: leg).transferRequest(amount: 60)

        #expect(request.fromAccountId == "bank")
        #expect(request.toAccountId == "card")
        #expect(request.amount == 60)
        #expect(request.postDate == "2026-12-06")
        #expect(request.description == nil)
    }
}
