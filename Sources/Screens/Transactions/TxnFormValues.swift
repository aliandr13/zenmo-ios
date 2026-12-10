import Foundation

/// Whether the transaction form adds a new row or edits an existing one (ZEN-077).
enum TxnFormMode: Identifiable {
    case add
    case edit(TxnResponse)

    var id: String {
        switch self {
        case .add: "add"
        case .edit(let txn): txn.id
        }
    }
}

/// The values the transaction form edits: blank for a new row, or prefilled from an existing one (like the web's
/// `txnToForm`). The amount is shown positive; the sign comes from `kind`.
struct TxnFormValues: Equatable {
    var kind: TxnKind
    /// The account; for a transfer, the account the money leaves ("From").
    var accountId: String
    /// Transfer only: the account the money goes to.
    var toAccountId = ""
    var categoryId = ""
    var transactionDate: Date
    /// Only sent when `status` is POSTED.
    var postDate: Date
    var amountText = ""
    var description = ""
    var status: TxnStatus = .posted
    var merchant = ""

    /// A new row of the given type, dated today.
    init(kind: TxnKind, accountId: String, today: Date = Date()) {
        self.kind = kind
        self.accountId = accountId
        transactionDate = today
        postDate = today
    }

    /// Prefilled from an existing row. For a transfer leg, From is the outgoing (negative) side's account and To the
    /// incoming one's, whichever leg was opened; the side of a deleted account is "".
    init(editing txn: TxnResponse, today: Date = Date()) {
        let date = DateOnlyFormatter.date(from: txn.transactionDate) ?? today
        self.init(kind: .expense, accountId: txn.accountId, today: date)
        if txn.isTransfer {
            let other = txn.counterpartAccountId ?? ""
            kind = .transfer
            accountId = txn.amount < 0 ? txn.accountId : other
            toAccountId = txn.amount < 0 ? other : txn.accountId
        } else {
            kind = txn.amount < 0 ? .expense : .income
            categoryId = txn.categoryId ?? ""
            merchant = txn.merchant ?? ""
        }
        amountText = "\(txn.amount.magnitude)"
        description = txn.description ?? ""
        status = txn.status
        postDate = Self.postDate(for: txn, transactionDate: date, today: today)
    }

    /// The row's post date. Rows posted before ZEN-025 have none: the transaction date. A pending row gets today (used
    /// only if the user marks it posted), but never a day before the transaction date (the API rejects that).
    private static func postDate(for txn: TxnResponse, transactionDate: Date, today: Date) -> Date {
        if let postDate = txn.postDate.flatMap(DateOnlyFormatter.date(from:)) { return postDate }
        if txn.status == .posted { return transactionDate }
        let calendar = Calendar.current
        return calendar.startOfDay(for: today) < transactionDate ? transactionDate : today
    }
}

extension TxnFormValues {
    /// The first problem with the form, or `nil` when it can be saved. `currency` is the selected account's.
    func validationError(currency: String?) -> String? {
        let isTransfer = kind == .transfer
        if accountId.isEmpty || currency == nil {
            return isTransfer ? "Select the account to transfer from" : "Select an account"
        }
        if isTransfer && toAccountId.isEmpty {
            return "Select the account to transfer to"
        }
        guard let magnitude = Decimal(string: amountText) else { return "Enter a valid amount" }
        return magnitude > 0 ? nil : "Amount must be greater than 0"
    }

    private var postDateToSend: String? {
        status == .posted ? DateOnlyFormatter.string(from: postDate) : nil
    }

    private var descriptionToSend: String? {
        let trimmed = description.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    func transferRequest(amount: Decimal) -> TransferRequest {
        TransferRequest(
            fromAccountId: accountId,
            toAccountId: toAccountId,
            amount: amount,
            transactionDate: DateOnlyFormatter.string(from: transactionDate),
            postDate: postDateToSend,
            description: descriptionToSend,
            status: status
        )
    }

    /// The request for a plain transaction: the amount signed by `kind`, in the account's `currency`.
    func transactionRequest(magnitude: Decimal, currency: String) -> TxnRequest {
        TxnRequest(
            accountId: accountId,
            categoryId: categoryId.isEmpty ? nil : categoryId,
            transactionDate: DateOnlyFormatter.string(from: transactionDate),
            postDate: postDateToSend,
            amount: kind.signedAmount(magnitude),
            currency: currency,
            description: descriptionToSend,
            merchant: merchant.isEmpty ? nil : merchant,
            status: status
        )
    }
}

/// `yyyy-MM-dd` dates as local calendar days, in the device's zone (not UTC, ZEN-071).
enum DateOnlyFormatter {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func string(from date: Date) -> String {
        formatter.string(from: date)
    }

    /// Start of that day in the device's zone; `nil` if the text is not a `yyyy-MM-dd` date.
    static func date(from string: String) -> Date? {
        formatter.date(from: string)
    }
}
