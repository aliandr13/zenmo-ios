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

    /// `true` when the pending amount shows as non-zero in the account's currency.
    var hasPending: Bool { !pending.isZeroWhenRounded(currency: currency) }

    /// Current balance once the pending transactions post.
    var balanceWithPending: Decimal { currentBalance + pending }

    /// Picker label that tells apart accounts with the same name, e.g. "AmEx - Credit".
    var pickerLabel: String { "\(name) - \(type.displayName)" }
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
}

struct PageTxnResponse: Codable, Sendable {
    let content: [TxnResponse]
    let totalElements: Int
    let totalPages: Int
    let number: Int
    let last: Bool
}

// MARK: - Internal

struct APIErrorBody: Decodable, Sendable {
    let message: String?
}
