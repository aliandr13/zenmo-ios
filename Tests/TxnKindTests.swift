import Foundation
import Testing
@testable import ZenmoApp

@Suite("Add-transaction type: expense, income, transfer")
struct TxnKindTests {
    private let decoder = JSONDecoder()

    @Test("The amount is entered positive; only an expense is sent negative", arguments: [
        (TxnKind.expense, "-12.34"),
        (TxnKind.income, "12.34"),
        (TxnKind.transfer, "12.34"),
    ])
    func signedAmount(kind: TxnKind, expected: String) throws {
        let magnitude = try #require(Decimal(string: "12.34"))
        #expect(kind.signedAmount(magnitude) == Decimal(string: expected))
    }

    @Test("Short labels; Expense is the first segment")
    func labels() {
        #expect(TxnKind.allCases.map(\.displayName) == ["Expense", "Income", "Transfer"])
    }

    @Test("Transfer To choices: not the From account, not archived, same currency only")
    func transferTargets() throws {
        let accounts = try decoder.decode([AccountResponse].self, from: json("""
            [
              {"id": "from", "name": "Bank", "type": "CHECKING", "currency": "USD", "currentBalance": 0,
               "archived": false},
              {"id": "card", "name": "AmEx", "type": "CREDIT", "currency": "USD", "currentBalance": 0,
               "archived": false},
              {"id": "old", "name": "Old", "type": "SAVINGS", "currency": "USD", "currentBalance": 0,
               "archived": true},
              {"id": "eur", "name": "Euro", "type": "CHECKING", "currency": "EUR", "currentBalance": 0,
               "archived": false}
            ]
            """))

        #expect(accounts.transferTargets(from: "from").map(\.id) == ["card"])
        #expect(accounts.transferTargets(from: "eur").isEmpty)
        // No From account yet: every active account.
        #expect(accounts.transferTargets(from: "").map(\.id) == ["from", "card", "eur"])
        // Editing a transfer that already uses an archived account: it stays a choice.
        #expect(accounts.transferTargets(from: "from", keeping: ["from", "old"]).map(\.id) == ["card", "old"])
        #expect(accounts.selectable().map(\.id) == ["from", "card", "eur"])
        #expect(accounts.selectable(keeping: ["old"]).map(\.id) == ["from", "card", "old", "eur"])
    }

    @Test("Delete confirmation: a transfer deletes both sides")
    func deleteConfirmation() throws {
        let rows = try decoder.decode([TxnResponse].self, from: json("""
            [
              {"id": "t1", "accountId": "a1", "transactionDate": "2026-12-09", "amount": -50, "currency": "USD",
               "status": "POSTED", "transferId": "x1", "counterpartAccountId": "a2"},
              {"id": "t2", "accountId": "a1", "transactionDate": "2026-12-09", "amount": -5, "currency": "USD",
               "status": "POSTED"}
            ]
            """))

        #expect(rows[0].deleteConfirmation.contains("Both sides will be deleted"))
        #expect(rows[1].deleteConfirmation == "Delete this transaction? This action cannot be undone.")
    }

    @Test("Transfer leg label: To for the outgoing side, From for the incoming one, deleted account")
    func transferLabel() throws {
        let legs = try decoder.decode([TxnResponse].self, from: json("""
            [
              {"id": "t1", "accountId": "a1", "transactionDate": "2026-12-09", "amount": -50, "currency": "USD",
               "status": "POSTED", "transferId": "x1", "counterpartAccountId": "a2"},
              {"id": "t2", "accountId": "a2", "transactionDate": "2026-12-09", "amount": 50, "currency": "USD",
               "status": "POSTED", "transferId": "x1", "counterpartAccountId": "a1"},
              {"id": "t3", "accountId": "a1", "transactionDate": "2026-12-09", "amount": -5, "currency": "USD",
               "status": "POSTED", "transferId": null, "counterpartAccountId": null}
            ]
            """))

        #expect(legs[0].transferLabel(counterpartLabel: "AmEx - Credit") == "To AmEx - Credit")
        #expect(legs[1].transferLabel(counterpartLabel: "Bank - Checking") == "From Bank - Checking")
        #expect(legs[0].transferLabel(counterpartLabel: nil) == "To deleted account")
        #expect(legs[2].transferLabel(counterpartLabel: "AmEx - Credit") == nil)
    }
}
