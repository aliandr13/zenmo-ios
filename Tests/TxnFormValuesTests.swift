import Foundation
import Testing
@testable import ZenmoApp

/// Prefilling the transaction form from an existing row (ZEN-077), like the web's `txnToForm`.
@Suite("Transaction form: values for editing a row")
struct TxnFormValuesTests {
    private let decoder = JSONDecoder()
    private let german = Locale(identifier: "de_DE")
    private let american = Locale(identifier: "en_US")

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
            """), today: try day("2026-12-10"), locale: american)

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
        let values = TxnFormValues(
            editing: try txn(#""amount": 250, "status": "POSTED", "postDate": "2026-12-05""#), locale: american
        )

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

        let values = TxnFormValues(editing: leg, locale: american)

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
        #expect(values.validationError(currency: nil, locale: american) == "Select an account")
        values.kind = .transfer
        #expect(values.validationError(currency: nil, locale: american) == "Select the account to transfer from")
        values.accountId = "a1"
        #expect(values.validationError(currency: "USD", locale: american) == "Select the account to transfer to")
        values.toAccountId = "a2"
        values.amountText = "abc"
        #expect(values.validationError(currency: "USD", locale: american) == "Enter a valid amount")
        values.amountText = "-5"
        #expect(values.validationError(currency: "USD", locale: american) == "Amount must be greater than 0")
        values.amountText = "5"
        #expect(values.validationError(currency: "USD", locale: american) == nil)
    }

    @Test("An edited expense saves negative with its fields; Pending sends no post date")
    func editedExpenseRequest() throws {
        var values = TxnFormValues(editing: try txn("""
            "amount": -19.99, "categoryId": "c1", "description": " Lunch ", "merchant": " Cafe ",
            "status": "POSTED", "postDate": "2026-12-07"
            """))
        let posted = values.transactionRequest(magnitude: 25, currency: "USD")
        #expect(posted.amount == -25)
        #expect(posted.categoryId == "c1")
        #expect(posted.description == "Lunch")
        #expect(posted.merchant == "Cafe")
        #expect(posted.postDate == "2026-12-07")
        #expect(posted.transactionDate == "2026-12-05")

        values.status = .pending
        values.kind = .income
        values.merchant = "   "
        let pending = values.transactionRequest(magnitude: 25, currency: "USD")
        #expect(pending.amount == 25)
        #expect(pending.postDate == nil)
        #expect(pending.merchant == nil)
    }

    @Test("An edited expense sends its bill back unchanged; as income it drops it (#38)")
    func billRoundTrip() throws {
        var values = TxnFormValues(editing: try txn("""
            "amount": -45.50, "status": "PENDING", "billId": "b1"
            """))
        #expect(values.billId == "b1")
        #expect(values.transactionRequest(magnitude: 45, currency: "USD").billId == "b1")

        values.kind = .income
        #expect(values.transactionRequest(magnitude: 45, currency: "USD").billId == nil)

        // Moved to an account in another currency: unlinked, so the edit can be saved (no bill picker on iOS).
        values.kind = .expense
        #expect(values.transactionRequest(magnitude: 45, currency: "usd").billId == "b1")
        #expect(values.transactionRequest(magnitude: 45, currency: "EUR").billId == nil)

        let unlinked = TxnFormValues(editing: try txn(#""amount": -5, "status": "PENDING""#))
        #expect(unlinked.billId == nil)
        #expect(TxnFormValues(kind: .expense, accountId: "a1").billId == nil)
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

    // MARK: - Amount text (decimal separator)

    @Test("Amount text is read in full with the locale's separator or a dot, else rejected", arguments: [
        ("de_DE", "19,95", "19.95"),
        ("de_DE", "19.95", "19.95"),
        ("de_DE", " 20,5 ", "20.5"),
        ("de_DE", ",5", "0.5"),
        ("de_DE", "-5", "-5"),
        // A lone dot is the decimal separator even where it groups thousands (see `AmountText`).
        ("de_DE", "1.234", "1.234"),
        ("en_US", "19.95", "19.95"),
        ("en_US", "19.", "19"),
        ("en_US", "250", "250"),
    ])
    func amountParsed(locale: String, text: String, expected: String) {
        #expect(AmountText.decimal(from: text, locale: Locale(identifier: locale)) == Decimal(string: expected))
    }

    @Test("Text that isn't a plain number is rejected, never truncated", arguments: [
        ("en_US", "20,5"),
        ("en_US", "1,234.50"),
        ("de_DE", "1.234,50"),
        ("de_DE", "19,9,5"),
        ("en_US", ""),
        ("en_US", "."),
        ("en_US", "12abc"),
        ("en_US", "--5"),
    ])
    func amountRejected(locale: String, text: String) {
        #expect(AmountText.decimal(from: text, locale: Locale(identifier: locale)) == nil)
    }

    @Test("An edited amount is prefilled with the locale's separator and reads back unchanged")
    func amountPrefillRoundTrip() throws {
        let values = TxnFormValues(editing: try txn(#""amount": -19.99, "status": "PENDING""#), locale: german)

        #expect(values.amountText == "19,99")
        #expect(values.amount(locale: german) == Decimal(string: "19.99"))
        #expect(values.validationError(currency: "EUR", locale: german) == nil)
        #expect(AmountText.string(from: 250, locale: german) == "250")
    }

    // MARK: - Edit-mode rules

    @Test("Adding: every type, no kept accounts, not an incomplete transfer")
    func addMode() {
        let mode = TxnFormMode.add
        #expect(mode.editing == nil)
        #expect(mode.kinds == [.expense, .income, .transfer])
        #expect(mode.keptAccountIds.isEmpty)
        #expect(!mode.isIncompleteTransfer)
    }

    @Test("Editing a transaction: Expense or Income only; its account stays selectable")
    func editTransactionMode() throws {
        let mode = TxnFormMode.edit(try txn(#""amount": -5, "status": "POSTED""#))
        #expect(mode.kinds == [.expense, .income])
        #expect(mode.keptAccountIds == ["a1"])
        #expect(!mode.isIncompleteTransfer)
    }

    @Test("Editing a transfer: locked to Transfer; both accounts kept; incomplete when the other one was deleted",
          arguments: [("\"a2\"", Set(["a1", "a2"]), false), ("null", Set(["a1"]), true)])
    func editTransferMode(counterpart: String, kept: Set<String>, incomplete: Bool) throws {
        let mode = TxnFormMode.edit(try txn("""
            "amount": -50, "status": "POSTED", "transferId": "x1", "counterpartAccountId": \(counterpart)
            """))
        #expect(mode.kinds == [.transfer])
        #expect(mode.keptAccountIds == kept)
        #expect(mode.isIncompleteTransfer == incomplete)
    }
}
