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
    /// Accounts a transaction can use: archived ones are left out, unless the edited row already uses them.
    func selectable(keeping keptIds: Set<String> = []) -> [AccountResponse] {
        filter { !$0.archived || keptIds.contains($0.id) }
    }

    /// Transfer "To" choices for the given From account: another account in its currency (the API accepts
    /// same-currency transfers only), not archived unless the edited transfer already uses it. Without a From
    /// account, every selectable account.
    func transferTargets(from fromAccountId: String, keeping keptIds: Set<String> = []) -> [AccountResponse] {
        let currency = first { $0.id == fromAccountId }?.currency
        return selectable(keeping: keptIds).filter { account in
            account.id != fromAccountId && (currency == nil || account.currency == currency)
        }
    }
}

extension TxnResponse {
    /// Delete confirmation: a transfer leg deletes both sides.
    var deleteConfirmation: String {
        isTransfer
            ? "Delete this transfer? Both sides will be deleted. This action cannot be undone."
            : "Delete this transaction? This action cannot be undone."
    }

    /// For a transfer leg, "To AmEx - Credit" (money left this account) or "From Checking - Checking";
    /// `counterpartLabel` is `nil` when the other account was deleted. `nil` for a plain transaction.
    func transferLabel(counterpartLabel: String?) -> String? {
        guard isTransfer else { return nil }
        let other = counterpartLabel ?? "deleted account"
        return amount < 0 ? "To \(other)" : "From \(other)"
    }
}
