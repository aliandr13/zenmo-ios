import SwiftUI

/// Add-transaction sheet: Expense (default), Income or Transfer, like the web's form.
struct AddTransactionView: View {
    @ObservedObject var viewModel: TransactionsViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var kind: TxnKind
    /// The account; for a transfer, the account the money leaves ("From").
    @State private var accountId: String
    /// Transfer only: the account the money goes to.
    @State private var toAccountId = ""
    @State private var categoryId = ""
    @State private var date = Date()
    @State private var postDate = Date()
    /// Entered as a positive number; the sign comes from `kind`.
    @State private var amountText = ""
    @State private var description = ""
    @State private var status: TxnStatus = .posted
    @State private var merchant = ""
    @State private var errorMessage: String?
    @State private var submitting = false

    init(viewModel: TransactionsViewModel) {
        self.viewModel = viewModel
        _kind = State(initialValue: viewModel.lastAddedKind)
        // Viewing one account: a new transaction is most likely for it (unless it is archived).
        let selected = viewModel.activeAccounts.first { $0.id == viewModel.selectedAccountId }
        _accountId = State(initialValue: selected?.id ?? "")
    }

    private var isTransfer: Bool { kind == .transfer }

    /// Transactions always use the selected account's currency (the API rejects a mismatch).
    private var currency: String? {
        viewModel.accounts.first { $0.id == accountId }?.currency
    }

    private var transferTargets: [AccountResponse] {
        viewModel.activeAccounts.transferTargets(from: accountId)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(TxnKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    if isTransfer {
                        Text("Moves money between your accounts, e.g. paying a credit card from checking. "
                            + "Not counted as an expense or income.")
                    }
                }

                Section {
                    if isTransfer {
                        transferAccountPickers
                    } else {
                        accountPicker
                        Picker("Category", selection: $categoryId) {
                            Text("None").tag("")
                            ForEach(viewModel.categories) { category in
                                Text(category.name).tag(category.id)
                            }
                        }
                    }
                    DatePicker("Transaction date", selection: $date, displayedComponents: .date)
                        .onChange(of: date) { oldDate, newDate in
                            // The posted date follows the transaction date while they are equal, and can never
                            // be earlier (the API rejects that).
                            let calendar = Calendar.current
                            if calendar.isDate(postDate, inSameDayAs: oldDate)
                                || calendar.startOfDay(for: postDate) < calendar.startOfDay(for: newDate) {
                                postDate = newDate
                            }
                        }
                    HStack {
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                        if let currency {
                            Text(currency).foregroundStyle(.secondary)
                        }
                    }
                    TextField("Description (optional)", text: $description)
                    Picker("Status", selection: $status) {
                        ForEach(TxnStatus.allCases, id: \.self) { status in
                            Text(status.displayName).tag(status)
                        }
                    }
                    .pickerStyle(.segmented)
                    if status == .posted {
                        DatePicker(
                            "Posted date",
                            selection: $postDate,
                            in: Calendar.current.startOfDay(for: date)...,
                            displayedComponents: .date
                        )
                    }
                    if !isTransfer {
                        TextField("Merchant (optional)", text: $merchant)
                    }
                } footer: {
                    Text(kind.amountHint + " Only posted transactions change the balance.")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(isTransfer ? "New Transfer" : "New Transaction")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submitting ? "Saving…" : "Save") {
                        Task { await submit() }
                    }
                    .disabled(submitting)
                }
            }
        }
    }

    private var accountPicker: some View {
        Picker("Account", selection: $accountId) {
            Text("Select").tag("")
            ForEach(viewModel.activeAccounts) { account in
                Text(account.pickerLabel).tag(account.id)
            }
        }
    }

    @ViewBuilder
    private var transferAccountPickers: some View {
        Picker("From account", selection: $accountId) {
            Text("Select").tag("")
            ForEach(viewModel.activeAccounts) { account in
                Text(account.pickerLabel).tag(account.id)
            }
        }
        .onChange(of: accountId) {
            // A To account that no longer fits the new From (the same account, another currency) is cleared.
            if !transferTargets.contains(where: { $0.id == toAccountId }) {
                toAccountId = ""
            }
        }
        Picker("To account", selection: $toAccountId) {
            Text("Select").tag("")
            ForEach(transferTargets) { account in
                Text(account.pickerLabel).tag(account.id)
            }
        }
        Text("Only accounts in the same currency.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func submit() async {
        if let message = validationError() {
            errorMessage = message
            return
        }
        guard let currency, let magnitude = Decimal(string: amountText) else { return }
        submitting = true
        errorMessage = nil
        do {
            if isTransfer {
                _ = try await TransfersAPI.create(transferRequest(amount: magnitude))
            } else {
                _ = try await TransactionsAPI.create(transactionRequest(magnitude: magnitude, currency: currency))
            }
            viewModel.lastAddedKind = kind
            submitting = false
            dismiss()
            await viewModel.reload()
        } catch {
            submitting = false
            errorMessage = error.localizedDescription
        }
    }

    /// The first problem with the form, or `nil` when it can be saved.
    private func validationError() -> String? {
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

    private func transferRequest(amount: Decimal) -> TransferRequest {
        TransferRequest(
            fromAccountId: accountId,
            toAccountId: toAccountId,
            amount: amount,
            transactionDate: DateOnlyFormatter.string(from: date),
            postDate: postDateToSend,
            description: descriptionToSend,
            status: status
        )
    }

    private func transactionRequest(magnitude: Decimal, currency: String) -> TxnRequest {
        TxnRequest(
            accountId: accountId,
            categoryId: categoryId.isEmpty ? nil : categoryId,
            transactionDate: DateOnlyFormatter.string(from: date),
            postDate: postDateToSend,
            amount: kind.signedAmount(magnitude),
            currency: currency,
            description: descriptionToSend,
            merchant: merchant.isEmpty ? nil : merchant,
            status: status
        )
    }
}

private enum DateOnlyFormatter {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // The picked date is a local calendar day: format it in the device's zone, not UTC (ZEN-071).
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func string(from date: Date) -> String {
        formatter.string(from: date)
    }
}
