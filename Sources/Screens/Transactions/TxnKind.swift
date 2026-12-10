import Foundation

/// Type picked in the add-transaction form (like the web). The amount is entered as a positive number and the sign
/// comes from the type. A transfer moves money between two of the user's accounts (ZEN-054) and has no category or
/// merchant.
enum TxnKind: String, CaseIterable, Sendable {
    case expense
    case income
    case transfer

    /// Short labels for the segmented control (the web says "Income / refund"; iOS keeps it short).
    var displayName: String {
        switch self {
        case .expense: "Expense"
        case .income: "Income"
        case .transfer: "Transfer"
        }
    }

    var amountHint: String {
        switch self {
        case .expense: "Decreases the account balance when posted."
        case .income: "Increases the account balance when posted."
        case .transfer: "Leaves the From account and is added to the To account when posted."
        }
    }

    /// The amount to send for a positive `magnitude`: negative for an expense; a transfer's amount is positive.
    func signedAmount(_ magnitude: Decimal) -> Decimal {
        self == .expense ? -magnitude : magnitude
    }
}

extension [AccountResponse] {
    /// Transfer "To" choices for the given From account: another, non-archived account in its currency
    /// (the API accepts same-currency transfers only). Without a From account, every active account.
    func transferTargets(from fromAccountId: String) -> [AccountResponse] {
        let currency = first { $0.id == fromAccountId }?.currency
        return filter { account in
            account.id != fromAccountId && !account.archived && (currency == nil || account.currency == currency)
        }
    }
}

extension TxnResponse {
    /// For a transfer leg, "To AmEx - Credit" (money left this account) or "From Checking - Checking";
    /// `counterpartLabel` is `nil` when the other account was deleted. `nil` for a plain transaction.
    func transferLabel(counterpartLabel: String?) -> String? {
        guard isTransfer else { return nil }
        let other = counterpartLabel ?? "deleted account"
        return amount < 0 ? "To \(other)" : "From \(other)"
    }
}
