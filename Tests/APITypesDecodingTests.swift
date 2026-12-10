import Foundation
import Testing
@testable import ZenmoApp

/// The fixtures mirror the back end's JSON (`AccountResponse`, `TransactionResponse` records), including fields iOS
/// does not decode yet (`createdAt`, `lastStatement`, `transferId`…): they must be ignored.
@Suite("API types: JSON decoding")
struct APITypesDecodingTests {
    private let decoder = JSONDecoder()
    /// Fixed locale, so formatted amounts don't depend on the simulator's region.
    private let usd = MoneyFormat(currency: "USD", locale: Locale(identifier: "en_US"))

    // MARK: - Accounts

    @Test("Credit account with every field, extra back-end fields ignored")
    func creditAccount() throws {
        let account = try decoder.decode(AccountResponse.self, from: json("""
            {
              "id": "0193a5b2-7c1e-7f00-8000-000000000001",
              "name": "AmEx",
              "type": "CREDIT",
              "currency": "USD",
              "creditLimit": 5000.00,
              "currentBalance": -1234.56,
              "statementBalance": 987.65,
              "paymentDueDay": 25,
              "closingDay": 31,
              "archived": false,
              "createdAt": "2026-11-25T10:15:30.123456Z",
              "pendingTotal": -42.10,
              "lastStatement": {
                "id": "0193a5b2-7c1e-7f00-8000-0000000000aa",
                "closingDate": "2026-11-30",
                "balance": 987.65
              },
              "statementMissing": false
            }
            """))

        #expect(account.id == "0193a5b2-7c1e-7f00-8000-000000000001")
        #expect(account.name == "AmEx")
        #expect(account.type == .credit)
        #expect(account.currency == "USD")
        #expect(account.creditLimit == Decimal(5000))
        #expect(account.currentBalance == Decimal(string: "-1234.56"))
        #expect(account.statementBalance == Decimal(string: "987.65"))
        #expect(account.paymentDueDay == 25)
        #expect(account.closingDay == 31)
        #expect(account.archived == false)
        #expect(account.pendingTotal == Decimal(string: "-42.10"))
        #expect(account.pendingLine(usd) == "Pending: -$42.10 · With pending: $1,276.66 (owed)")
        #expect(account.balanceWithPending == Decimal(string: "-1276.66"))
        #expect(account.pickerLabel == "AmEx - Credit")
    }

    @Test("Checking account: optional fields null or missing")
    func accountOptionalFields() throws {
        let account = try decoder.decode(AccountResponse.self, from: json("""
            {
              "id": "a1", "name": "Main", "type": "CHECKING", "currency": "EUR",
              "creditLimit": null, "currentBalance": 0, "paymentDueDay": null,
              "archived": true
            }
            """))

        #expect(account.type == .checking)
        #expect(account.creditLimit == nil)
        #expect(account.statementBalance == nil)
        #expect(account.paymentDueDay == nil)
        #expect(account.closingDay == nil)
        #expect(account.currentBalance == 0)
        #expect(account.archived)
        #expect(account.pendingTotal == nil)
        #expect(account.pending == 0)
        #expect(account.pendingLine(MoneyFormat(currency: "EUR")) == nil)
    }

    @Test("Pending: exact decimal sum with the balance; amounts that round to zero don't count", arguments: [
        ("0.1", "0.2", "0.3", true),
        ("100.00", "0", "100.00", false),
        ("100.00", "0.004", "100.004", false),
        ("100.00", "-0.005", "99.995", true),
    ])
    func pendingTotal(balance: String, pending: String, withPending: String, shown: Bool) throws {
        let account = try decoder.decode(AccountResponse.self, from: json("""
            {
              "id": "a1", "name": "Main", "type": "CHECKING", "currency": "USD",
              "currentBalance": \(balance), "pendingTotal": \(pending), "archived": false
            }
            """))

        #expect(account.balanceWithPending == Decimal(string: withPending))
        #expect((account.pendingLine(usd) != nil) == shown)
    }

    @Test("Pending line: \"(owed)\" only when the total with pending is negative", arguments: [
        ("100.00", "-20.00", "Pending: -$20.00 · With pending: $80.00"),
        ("100.00", "25.50", "Pending: $25.50 · With pending: $125.50"),
        ("10.00", "-30.00", "Pending: -$30.00 · With pending: $20.00 (owed)"),
        ("10.00", "-10.00", "Pending: -$10.00 · With pending: $0.00"),
    ])
    func pendingLine(balance: String, pending: String, line: String) throws {
        let account = try decoder.decode(AccountResponse.self, from: json("""
            {
              "id": "a1", "name": "Main", "type": "CHECKING", "currency": "USD",
              "currentBalance": \(balance), "pendingTotal": \(pending), "archived": false
            }
            """))

        #expect(account.pendingLine(usd) == line)
    }

    @Test("Zero after rounding uses the currency's minor units", arguments: [
        ("0.004", "USD", true),
        ("0.005", "USD", false),
        ("0.4", "JPY", true),
        ("0.0004", "BHD", true),
        ("0.0005", "BHD", false),
    ])
    func zeroWhenRounded(amount: String, currency: String, zero: Bool) throws {
        let value = try #require(Decimal(string: amount))
        #expect(value.isZeroWhenRounded(currency: currency) == zero)
    }

    @Test("Money formatting uses the currency, with an exact amount")
    func formattedMoney() {
        let locale = Locale(identifier: "en_US")
        #expect(Decimal(string: "-1234.56")?.formattedMoney(currency: "USD", locale: locale) == "-$1,234.56")
        #expect(Decimal(1000).formattedMoney(currency: "JPY", locale: locale) == "¥1,000")
    }

    @Test("A half rounds away from zero, so a non-zero amount never shows as zero", arguments: [
        ("0.005", "USD", "$0.01"),
        ("-0.005", "USD", "-$0.01"),
        ("0.5", "JPY", "¥1"),
        ("-0.5", "JPY", "-¥1"),
    ])
    func formattedMoneyHalf(amount: String, currency: String, shown: String) throws {
        let value = try #require(Decimal(string: amount))
        #expect(!value.isZeroWhenRounded(currency: currency))
        #expect(value.formattedMoney(currency: currency, locale: Locale(identifier: "en_US")) == shown)
    }

    @Test("Money amounts decode without binary floating-point error", arguments: [
        "0.1", "0.01", "19.99", "-1234.56", "99999999.99", "1E+2",
    ])
    func decimalPrecision(amount: String) throws {
        let account = try decoder.decode(AccountResponse.self, from: json("""
            {"id": "a1", "name": "N", "type": "CASH", "currency": "USD",
             "currentBalance": \(amount), "archived": false}
            """))

        #expect(account.currentBalance == Decimal(string: amount))
    }

    @Test("Every account type the back end sends decodes", arguments: [
        ("CHECKING", AccountType.checking), ("CASH", .cash), ("SAVINGS", .savings), ("CREDIT", .credit),
    ])
    func accountTypes(raw: String, expected: AccountType) throws {
        #expect(try decoder.decode(AccountType.self, from: json("\"\(raw)\"")) == expected)
    }

    @Test("An unknown account type fails the decode (no silent fallback)")
    func unknownAccountType() {
        #expect(throws: DecodingError.self) {
            try decoder.decode(AccountType.self, from: json("\"INVESTMENT\""))
        }
    }

    @Test("A required field missing fails the decode")
    func missingRequiredField() {
        #expect(throws: DecodingError.self) {
            try decoder.decode(AccountResponse.self, from: json("""
                {"id": "a1", "name": "N", "type": "CASH", "currency": "USD", "archived": false}
                """))
        }
    }

    @Test("Picker order: Credit, Checking, Cash, Savings, then name ignoring case and accents")
    func sortedForPicker() throws {
        let accounts = try decoder.decode([AccountResponse].self, from: json("""
            [
              {"id": "1", "name": "zeta", "type": "SAVINGS", "currency": "USD", "currentBalance": 0, "archived": false},
              {"id": "2", "name": "Wallet", "type": "CASH", "currency": "USD", "currentBalance": 0, "archived": false},
              {"id": "3", "name": "Éclair", "type": "CHECKING", "currency": "USD", "currentBalance": 0,
               "archived": false},
              {"id": "4", "name": "visa", "type": "CREDIT", "currency": "USD", "currentBalance": 0, "archived": false},
              {"id": "5", "name": "AmEx", "type": "CREDIT", "currency": "USD", "currentBalance": 0, "archived": false},
              {"id": "6", "name": "bank", "type": "CHECKING", "currency": "USD", "currentBalance": 0, "archived": false}
            ]
            """))

        #expect(accounts.sortedForPicker().map(\.id) == ["5", "4", "6", "3", "2", "1"])
    }

    // MARK: - Transactions

    @Test("Page of transactions: posted and pending rows, transfer fields ignored")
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

        let pending = page.content[1]
        #expect(pending.status == .pending)
        #expect(pending.categoryId == nil)
        #expect(pending.postDate == nil)
        #expect(pending.amount == 250)
        #expect(pending.description == nil)
        #expect(pending.merchant == nil)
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

    // MARK: - Auth, categories, errors

    @Test("Tokens, current user and category")
    func authAndCategory() throws {
        let tokens = try decoder.decode(TokensResponse.self, from: json("""
            {"accessToken": "acc", "refreshToken": "ref", "tokenType": "Bearer", "expiresIn": 900}
            """))
        #expect(tokens.accessToken == "acc")
        #expect(tokens.refreshToken == "ref")

        let user = try decoder.decode(CurrentUser.self, from: json(#"{"userId": "u1", "email": "a@b.c"}"#))
        #expect(user.userId == "u1")
        #expect(user.email == "a@b.c")

        let category = try decoder.decode(CategoryResponse.self, from: json("""
            {"id": "c1", "name": "Food", "parentId": null, "color": "#ff8800"}
            """))
        #expect(category.name == "Food")
        #expect(category.parentId == nil)
        #expect(category.color == "#ff8800")
    }

    @Test("Error body: message read when present, nil otherwise")
    func errorBody() throws {
        let body = try decoder.decode(APIErrorBody.self, from: json("""
            {"status": 409, "error": "Conflict", "message": "Account name already exists", "path": "/api/accounts"}
            """))
        #expect(body.message == "Account name already exists")
        #expect(try decoder.decode(APIErrorBody.self, from: json("{}")).message == nil)
    }
}
