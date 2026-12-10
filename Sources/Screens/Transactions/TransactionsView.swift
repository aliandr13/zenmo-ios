import SwiftUI

struct TransactionsView: View {
    @StateObject private var viewModel = TransactionsViewModel()
    @State private var formMode: TxnFormMode?
    @State private var pendingDelete: TxnResponse?

    var body: some View {
        List {
            if let errorMessage = viewModel.errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }

            if !viewModel.isLoading && viewModel.transactions.isEmpty && viewModel.errorMessage == nil {
                Section {
                    Text("No transactions.").foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach(viewModel.transactions) { txn in
                    Button {
                        formMode = .edit(txn)
                    } label: {
                        TransactionRow(
                            txn: txn,
                            accountName: viewModel.accountName(for: txn.accountId),
                            categoryName: viewModel.categoryName(for: txn.categoryId),
                            transferLabel: viewModel.transferLabel(for: txn)
                        )
                    }
                    // A button row highlights on tap; primary tint keeps the row's text colours.
                    .tint(.primary)
                    .accessibilityHint("Edit")
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            pendingDelete = txn
                        }
                    }
                    .task { await viewModel.loadMoreIfNeeded(currentItem: txn) }
                }
                if viewModel.isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
            }
        }
        .navigationTitle("Transactions")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Button("All accounts") {
                        viewModel.selectedAccountId = nil
                        Task { await viewModel.reload() }
                    }
                    ForEach(viewModel.accounts) { account in
                        Button(account.pickerLabel) {
                            viewModel.selectedAccountId = account.id
                            Task { await viewModel.reload() }
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                Button {
                    formMode = .add
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .overlay {
            if viewModel.isLoading && viewModel.transactions.isEmpty {
                ProgressView()
            }
        }
        .refreshable { await viewModel.reload() }
        .task { await viewModel.loadInitial() }
        .sheet(item: $formMode) { mode in
            TransactionFormView(viewModel: viewModel, mode: mode)
        }
        .confirmationDialog(
            pendingDelete?.deleteConfirmation ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let txn = pendingDelete {
                    Task { await viewModel.delete(txn) }
                }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
    }
}

private struct TransactionRow: View {
    let txn: TxnResponse
    let accountName: String
    let categoryName: String?
    /// "To …" / "From …" for a transfer leg.
    let transferLabel: String?

    /// A transfer leg shows "⇄ To AmEx - Credit", followed by its description if it has one.
    private var title: String {
        guard let transferLabel else { return txn.description ?? "—" }
        let description = txn.description.map { " · \($0)" } ?? ""
        return "⇄ \(transferLabel)\(description)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(txn.amount.formattedMoney(currency: txn.currency))
                    .font(.body.weight(.medium))
            }
            HStack(spacing: 6) {
                Text(txn.transactionDate)
                Text("·")
                Text(accountName)
                if let categoryName {
                    Text("·")
                    Text(categoryName)
                }
                Spacer()
                statusBadge
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let merchant = txn.merchant, !merchant.isEmpty {
                Text(merchant)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var statusBadge: some View {
        Text(txn.status.displayName)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((txn.status == .posted ? Color.green : Color.orange).opacity(0.15))
            .foregroundStyle(txn.status == .posted ? .green : .orange)
            .clipShape(Capsule())
    }
}
