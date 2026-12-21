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

    /// The edited row; `nil` when adding.
    var editing: TxnResponse? {
        if case .edit(let txn) = self { return txn }
        return nil
    }

    /// Types the form offers: all when adding; a transfer stays a transfer, a transaction can't become one.
    var kinds: [TxnKind] {
        guard let editing else { return TxnKind.allCases }
        return editing.isTransfer ? [.transfer] : [.expense, .income]
    }

    /// Accounts the edited row already uses: they stay selectable even if archived.
    var keptAccountIds: Set<String> {
        guard let editing else { return [] }
        return Set([editing.accountId, editing.counterpartAccountId].compactMap { $0 })
    }

    /// Editing a transfer whose other account was deleted: it can only be deleted (the API rejects an update).
    var isIncompleteTransfer: Bool {
        guard let editing else { return false }
        return editing.isTransfer && editing.counterpartAccountId == nil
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
    /// The bill the edited expense pays (#38), sent back unchanged: there is no bill picker on iOS yet.
    var billId: String?
    /// The bill's currency: the edited row's, which the API checked against the bill when it was linked.
    var billCurrency: String?

    /// A new row of the given type, dated today.
    init(kind: TxnKind, accountId: String, today: Date = Date()) {
        self.kind = kind
        self.accountId = accountId
        transactionDate = today
        postDate = today
    }

    /// Prefilled from an existing row. For a transfer leg, From is the outgoing (negative) side's account and To the
    /// incoming one's, whichever leg was opened; the side of a deleted account is "".
    init(editing txn: TxnResponse, today: Date = Date(), locale: Locale = .current) {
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
            billId = txn.billId
            billCurrency = txn.billId == nil ? nil : txn.currency
        }
        amountText = AmountText.string(from: txn.amount.magnitude, locale: locale)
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
    /// The entered amount, read with the device's decimal separator; `nil` if the text is not a plain number.
    func amount(locale: Locale = .current) -> Decimal? {
        AmountText.decimal(from: amountText, locale: locale)
    }

    func validationError(currency: String?, locale: Locale = .current) -> String? {
        let isTransfer = kind == .transfer
        if accountId.isEmpty || currency == nil {
            return isTransfer ? "Select the account to transfer from" : "Select an account"
        }
        if isTransfer && toAccountId.isEmpty {
            return "Select the account to transfer to"
        }
        guard let magnitude = amount(locale: locale) else { return "Enter a valid amount" }
        return magnitude > 0 ? nil : "Amount must be greater than 0"
    }

    private var postDateToSend: String? {
        status == .posted ? DateOnlyFormatter.string(from: postDate) : nil
    }

    private var descriptionToSend: String? { Self.trimmedOrNil(description) }

    private static func trimmedOrNil(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func keepsBill(currency: String) -> Bool {
        guard kind == .expense, let billCurrency else { return false }
        return billCurrency.caseInsensitiveCompare(currency) == .orderedSame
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

    /// The request for a plain transaction: the amount signed by `kind`, in the account's `currency`. The bill is kept
    /// only while the row stays an expense in the bill's currency (the API rejects anything else with 400, and with no
    /// bill picker the user couldn't unlink it to save): moved to an account in another currency, it is unlinked.
    func transactionRequest(magnitude: Decimal, currency: String) -> TxnRequest {
        TxnRequest(
            accountId: accountId,
            categoryId: categoryId.isEmpty ? nil : categoryId,
            transactionDate: DateOnlyFormatter.string(from: transactionDate),
            postDate: postDateToSend,
            amount: kind.signedAmount(magnitude),
            currency: currency,
            description: descriptionToSend,
            merchant: Self.trimmedOrNil(merchant),
            status: status,
            billId: keepsBill(currency: currency) ? billId : nil
        )
    }
}

/// Amount text in the form. The decimal pad shows the locale's separator (`,` in e.g. de_DE), which
/// `Decimal(string:)` would stop at ("19,95" → 19), so the text is read in full or rejected: digits with one decimal
/// separator — the locale's or `.` — and an optional leading `-` (so a negative amount gets its own message). Grouping
/// separators are not supported: text with both separators ("1.234,50") is rejected, but where the locale's separator
/// is not a dot, a lone dot is read as the decimal one ("1.234" in de_DE → 1.234). That keeps a pasted "19.95" working;
/// the decimal pad there has no `.` key, so it takes a paste or a hardware keyboard.
enum AmountText {
    static func decimal(from text: String, locale: Locale = .current) -> Decimal? {
        var normalized = text.trimmingCharacters(in: .whitespaces)
        let separator = locale.decimalSeparator ?? "."
        if separator != "." {
            normalized = normalized.replacingOccurrences(of: separator, with: ".")
        }
        guard normalized.wholeMatch(of: /-?(\d+\.?\d*|\.\d+)/) != nil else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// The amount with the locale's decimal separator and no grouping, so it can be edited and read back.
    static func string(from amount: Decimal, locale: Locale = .current) -> String {
        let plain = "\(amount)"
        let separator = locale.decimalSeparator ?? "."
        return separator == "." ? plain : plain.replacingOccurrences(of: ".", with: separator)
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
