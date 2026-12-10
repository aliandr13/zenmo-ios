import SwiftUI

/// Add or edit a transaction (ZEN-077): Expense (default), Income or Transfer, like the web's form. Editing a plain
/// transaction can switch between Expense and Income only; editing a transfer leg edits the whole transfer.
struct TransactionFormView: View {
    @ObservedObject var viewModel: TransactionsViewModel
    @Environment(\.dismiss) private var dismiss

    /// The edited row; `nil` when adding.
    private let editing: TxnResponse?
    /// Accounts the edited row already uses: they stay selectable even if archived.
    private let keptAccountIds: Set<String>
    /// Editing a transfer whose other account was deleted: it can only be deleted (the API rejects an update).
    private let isIncompleteTransfer: Bool

    @State private var values: TxnFormValues
    @State private var errorMessage: String?
    @State private var submitting = false
    @State private var confirmingDelete = false

    init(viewModel: TransactionsViewModel, mode: TxnFormMode) {
        self.viewModel = viewModel
        switch mode {
        case .add:
            editing = nil
            keptAccountIds = []
            isIncompleteTransfer = false
            // Viewing one account: a new transaction is most likely for it (unless it is archived).
            let selected = viewModel.accounts.selectable().first { $0.id == viewModel.selectedAccountId }
            _values = State(initialValue: TxnFormValues(kind: viewModel.lastAddedKind, accountId: selected?.id ?? ""))
        case .edit(let txn):
            let values = TxnFormValues(editing: txn)
            editing = txn
            keptAccountIds = Set([values.accountId, values.toAccountId].filter { !$0.isEmpty })
            isIncompleteTransfer = txn.isTransfer && (values.accountId.isEmpty || values.toAccountId.isEmpty)
            _values = State(initialValue: values)
        }
    }

    private var isTransfer: Bool { values.kind == .transfer }

    /// Types the form offers: all when adding; a transfer stays a transfer, a transaction can't become one.
    private var kinds: [TxnKind] {
        guard let editing else { return TxnKind.allCases }
        return editing.isTransfer ? [.transfer] : [.expense, .income]
    }

    private var title: String {
        switch (editing != nil, isTransfer) {
        case (false, false): "New Transaction"
        case (false, true): "New Transfer"
        case (true, false): "Edit Transaction"
        case (true, true): "Edit Transfer"
        }
    }

    /// Transactions always use the selected account's currency (the API rejects a mismatch).
    private var currency: String? {
        viewModel.accounts.first { $0.id == values.accountId }?.currency
    }

    private var accounts: [AccountResponse] {
        viewModel.accounts.selectable(keeping: keptAccountIds)
    }

    private var transferTargets: [AccountResponse] {
        viewModel.accounts.transferTargets(from: values.accountId, keeping: keptAccountIds)
    }

    var body: some View {
        NavigationStack {
            Form {
                typeSection
                fieldsSection.disabled(isIncompleteTransfer)
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
                if let editing {
                    deleteSection(editing)
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submitting ? "Saving…" : "Save") {
                        Task { await submit() }
                    }
                    .disabled(submitting || isIncompleteTransfer)
                }
            }
        }
    }

    private var typeSection: some View {
        Section {
            Picker("Type", selection: $values.kind) {
                ForEach(kinds, id: \.self) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .disabled(kinds.count < 2)
        } footer: {
            if isIncompleteTransfer {
                Text("The other account of this transfer was deleted. It can only be deleted.")
                    .foregroundStyle(.orange)
            } else if isTransfer {
                Text("Moves money between your accounts, e.g. paying a credit card from checking. "
                    + "Not counted as an expense or income.")
            }
        }
    }

    private var fieldsSection: some View {
        Section {
            if isTransfer {
                transferAccountPickers
            } else {
                accountPicker
                Picker("Category", selection: $values.categoryId) {
                    Text("None").tag("")
                    ForEach(viewModel.categories) { category in
                        Text(category.name).tag(category.id)
                    }
                }
            }
            DatePicker("Transaction date", selection: $values.transactionDate, displayedComponents: .date)
                .onChange(of: values.transactionDate) { oldDate, newDate in
                    // The posted date follows the transaction date while they are equal, and can never
                    // be earlier (the API rejects that).
                    let calendar = Calendar.current
                    if calendar.isDate(values.postDate, inSameDayAs: oldDate)
                        || calendar.startOfDay(for: values.postDate) < calendar.startOfDay(for: newDate) {
                        values.postDate = newDate
                    }
                }
            HStack {
                TextField("Amount", text: $values.amountText)
                    .keyboardType(.decimalPad)
                if let currency {
                    Text(currency).foregroundStyle(.secondary)
                }
            }
            TextField("Description (optional)", text: $values.description)
            Picker("Status", selection: $values.status) {
                ForEach(TxnStatus.allCases, id: \.self) { status in
                    Text(status.displayName).tag(status)
                }
            }
            .pickerStyle(.segmented)
            if values.status == .posted {
                DatePicker(
                    "Posted date",
                    selection: $values.postDate,
                    in: Calendar.current.startOfDay(for: values.transactionDate)...,
                    displayedComponents: .date
                )
            }
            if !isTransfer {
                TextField("Merchant (optional)", text: $values.merchant)
            }
        } footer: {
            Text(values.kind.amountHint + " Only posted transactions change the balance.")
        }
    }

    private var accountPicker: some View {
        Picker("Account", selection: $values.accountId) {
            Text("Select").tag("")
            ForEach(accounts) { account in
                Text(account.pickerLabel).tag(account.id)
            }
        }
    }

    @ViewBuilder
    private var transferAccountPickers: some View {
        Picker("From account", selection: $values.accountId) {
            Text("Select").tag("")
            ForEach(accounts) { account in
                Text(account.pickerLabel).tag(account.id)
            }
        }
        .onChange(of: values.accountId) {
            // A To account that no longer fits the new From (the same account, another currency) is cleared.
            if !transferTargets.contains(where: { $0.id == values.toAccountId }) {
                values.toAccountId = ""
            }
        }
        Picker("To account", selection: $values.toAccountId) {
            Text("Select").tag("")
            ForEach(transferTargets) { account in
                Text(account.pickerLabel).tag(account.id)
            }
        }
        Text("Only accounts in the same currency.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func deleteSection(_ txn: TxnResponse) -> some View {
        Section {
            Button(txn.isTransfer ? "Delete transfer" : "Delete transaction", role: .destructive) {
                confirmingDelete = true
            }
            .disabled(submitting)
        }
        .confirmationDialog(txn.deleteConfirmation, isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { await delete(txn) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func submit() async {
        if let message = values.validationError(currency: currency) {
            errorMessage = message
            return
        }
        guard let currency, let magnitude = Decimal(string: values.amountText) else { return }
        submitting = true
        errorMessage = nil
        do {
            try await save(magnitude: magnitude, currency: currency)
            submitting = false
            dismiss()
            await viewModel.reload()
        } catch {
            submitting = false
            errorMessage = error.localizedDescription
        }
    }

    /// Creates the row, or updates the edited one (a transfer leg through its transfer, which changes both sides).
    private func save(magnitude: Decimal, currency: String) async throws {
        if isTransfer {
            let request = values.transferRequest(amount: magnitude)
            if let transferId = editing?.transferId {
                _ = try await TransfersAPI.update(id: transferId, request)
            } else {
                _ = try await TransfersAPI.create(request)
            }
        } else {
            let request = values.transactionRequest(magnitude: magnitude, currency: currency)
            if let editing {
                _ = try await TransactionsAPI.update(id: editing.id, request)
            } else {
                _ = try await TransactionsAPI.create(request)
            }
        }
        if editing == nil {
            viewModel.lastAddedKind = values.kind
        }
    }

    private func delete(_ txn: TxnResponse) async {
        submitting = true
        errorMessage = nil
        do {
            try await viewModel.performDelete(txn)
            submitting = false
            dismiss()
        } catch {
            submitting = false
            errorMessage = error.localizedDescription
        }
    }
}
