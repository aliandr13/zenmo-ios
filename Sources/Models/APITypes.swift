import Foundation

// MARK: - Auth

struct LoginRequest: Codable, Sendable {
    let email: String
    let password: String
}

struct RegisterRequest: Codable, Sendable {
    let email: String
    let password: String
}

struct TokensResponse: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
}

struct RefreshRequest: Codable, Sendable {
    let refreshToken: String
}

struct CurrentUser: Codable, Sendable {
    let userId: String
    let email: String
}

// MARK: - Accounts

enum AccountType: String, Codable, CaseIterable, Sendable {
    case checking = "CHECKING"
    case cash = "CASH"
    case savings = "SAVINGS"
    case credit = "CREDIT"

    var displayName: String {
        switch self {
        case .checking: "Checking"
        case .cash: "Cash"
        case .savings: "Savings"
        case .credit: "Credit"
        }
    }

    /// Display order in account pickers: Credit, Checking, Cash, Savings (same as the web UI).
    var sortOrder: Int {
        switch self {
        case .credit: 0
        case .checking: 1
        case .cash: 2
        case .savings: 3
        }
    }
}

struct AccountResponse: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let type: AccountType
    let currency: String
    let creditLimit: Decimal?
    let currentBalance: Decimal
    let statementBalance: Decimal?
    let paymentDueDay: Int?
    let closingDay: Int?
    let archived: Bool
    /// Sum of the account's PENDING transactions (not part of `currentBalance`, which counts POSTED only).
    /// The back end always sends it (0 when none); optional so a response without it still decodes.
    let pendingTotal: Decimal?

    /// Pending amount, 0 when missing.
    var pending: Decimal { pendingTotal ?? 0 }

    /// Current balance once the pending transactions post.
    var balanceWithPending: Decimal { currentBalance + pending }

    /// Picker label that tells apart accounts with the same name, e.g. "AmEx - Credit".
    var pickerLabel: String { "\(name) - \(type.displayName)" }
}

extension AccountResponse {
    /// "Pending: -$42.10 · With pending: $1,276.66 (owed)", like the web's Pending column and its "With pending"
    /// hint (ZEN-062): the total is shown without its sign, with "(owed)" when it is negative.
    /// `nil` when the pending amount shows as zero. `money` must be a `MoneyFormat` for this account's currency.
    func pendingLine(_ money: MoneyFormat) -> String? {
        if money.isZero(pending) { return nil }
        let total = balanceWithPending
        let owed = total < 0 && !money.isZero(total) ? " (owed)" : ""
        return "Pending: \(money.string(pending)) · With pending: \(money.string(abs(total)))\(owed)"
    }
}

extension [AccountResponse] {
    /// Ordered for pickers: by type (Credit, Checking, Cash, Savings), then by name ignoring case and accents.
    func sortedForPicker() -> [AccountResponse] {
        sorted { lhs, rhs in
            if lhs.type.sortOrder != rhs.type.sortOrder { return lhs.type.sortOrder < rhs.type.sortOrder }
            return lhs.name.compare(rhs.name, options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                == .orderedAscending
        }
    }
}

// MARK: - Categories

struct CategoryResponse: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let parentId: String?
    let color: String?
}

// MARK: - Transactions

enum TxnStatus: String, Codable, CaseIterable, Sendable {
    case pending = "PENDING"
    case posted = "POSTED"

    var displayName: String {
        switch self {
        case .pending: "Pending"
        case .posted: "Posted"
        }
    }
}

struct TxnResponse: Codable, Identifiable, Sendable {
    let id: String
    let accountId: String
    let categoryId: String?
    let transactionDate: String
    let postDate: String?
    let amount: Decimal
    let currency: String
    let description: String?
    let merchant: String?
    let status: TxnStatus
    /// Set when this row is one side (leg) of a transfer between two accounts (ZEN-054); edit and delete it only
    /// through `/api/transfers/{transferId}` (the transaction endpoints return 409).
    let transferId: String?
    /// For a transfer leg: the other side's account (`nil` if that account was deleted, or not a transfer).
    let counterpartAccountId: String?
    /// The bill this expense pays (#38). The transaction PUT is a full replace: an edit must send it back, or the
    /// bill is unlinked.
    let billId: String?

    var isTransfer: Bool { transferId != nil }
}

struct TxnRequest: Codable, Sendable {
    let accountId: String
    let categoryId: String?
    let transactionDate: String
    let postDate: String?
    let amount: Decimal
    let currency: String
    let description: String?
    let merchant: String?
    let status: TxnStatus
    /// The bill this expense pays (#38); `nil` (left out) unlinks it. Only with a negative amount.
    var billId: String?
}

struct PageTxnResponse: Codable, Sendable {
    let content: [TxnResponse]
    let totalElements: Int
    let totalPages: Int
    let number: Int
    let last: Bool
}

// MARK: - Transfers

/// Moves `amount` (positive) from one account to another of the same currency (ZEN-054).
struct TransferRequest: Codable, Sendable {
    let fromAccountId: String
    let toAccountId: String
    let amount: Decimal
    let transactionDate: String
    /// Required when `status` is POSTED; `nil` (left out of the JSON) for PENDING.
    let postDate: String?
    let description: String?
    let status: TxnStatus
}

struct TransferResponse: Codable, Identifiable, Sendable {
    let id: String
    /// `nil` if that account (and so that side of the transfer) was deleted.
    let fromAccountId: String?
    let toAccountId: String?
    let outTransactionId: String?
    let inTransactionId: String?
    let amount: Decimal
    let currency: String
    let transactionDate: String
    let postDate: String?
    let description: String?
    let status: TxnStatus
}

// MARK: - Internal

struct APIErrorBody: Decodable, Sendable {
    let message: String?
}
