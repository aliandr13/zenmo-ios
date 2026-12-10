import Foundation
import Testing
@testable import ZenmoApp

extension UsesStubServer {
    @Suite("Accounts view model")
    @MainActor
    struct AccountsViewModelTests {
        @Test("Accounts are grouped by type")
        func groups() async {
            let model = AccountsViewModel(client: StubServer { _, _ in (200, accountsJSON) }.makeClient())

            await model.load()

            #expect(model.creditAccounts.map(\.id) == ["c1"])
            #expect(model.checkingAndCashAccounts.map(\.id) == ["a1"])
            #expect(model.savingsAccounts.map(\.id) == ["s1"])
            #expect(!model.isLoading)
            #expect(model.errorMessage == nil)
        }

        @Test("A failed load shows the server's message")
        func loadFailure() async {
            let server = StubServer { _, _ in (500, json(#"{"message": "Database unavailable"}"#)) }
            let model = AccountsViewModel(client: server.makeClient())

            await model.load()

            #expect(model.accounts.isEmpty)
            #expect(model.errorMessage == "Database unavailable")
            #expect(!model.isLoading)
        }
    }
}

@Suite("Accounts: credit utilization")
struct CreditUtilizationTests {
    private let american = Locale(identifier: "en_US")

    @Test("Owed share of the limit (a negative balance is owed)", arguments: [
        ("-1000", "5000", "20%"),
        ("-1234.5", "5000", "24.7%"),
        ("0", "5000", "0%"),
        ("100", "1000", "-10%"),
    ])
    func utilization(balance: String, limit: String, expected: String) throws {
        let text = AccountsViewModel.utilizationText(
            balance: try #require(Decimal(string: balance)), limit: try #require(Decimal(string: limit)),
            locale: american
        )
        #expect(text == expected)
    }
}
