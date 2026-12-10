import SwiftUI

struct AccountsView: View {
    @StateObject private var viewModel = AccountsViewModel()

    var body: some View {
        List {
            if let errorMessage = viewModel.errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }

            if !viewModel.isLoading && viewModel.accounts.isEmpty && viewModel.errorMessage == nil {
                Section {
                    Text("No accounts.").foregroundStyle(.secondary)
                }
            }

            accountSection("Credit", accounts: viewModel.creditAccounts)
            accountSection("Checking & Cash", accounts: viewModel.checkingAndCashAccounts)
            accountSection("Savings", accounts: viewModel.savingsAccounts)
        }
        .navigationTitle("Accounts")
        .overlay {
            if viewModel.isLoading && viewModel.accounts.isEmpty {
                ProgressView()
            }
        }
        .refreshable { await viewModel.load() }
        .task { await viewModel.load() }
    }

    @ViewBuilder
    private func accountSection(_ title: String, accounts: [AccountResponse]) -> some View {
        if !accounts.isEmpty {
            Section(title) {
                ForEach(accounts) { account in
                    AccountRow(account: account)
                }
            }
        }
    }
}

private struct AccountRow: View {
    let account: AccountResponse

    var body: some View {
        // One formatter for every amount of the row.
        let money = MoneyFormat(currency: account.currency)
        VStack(alignment: .leading, spacing: 4) {
            Text(account.name)
                .font(.body)
            HStack {
                Text(money.string(account.currentBalance))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if account.type == .credit, let limit = account.creditLimit, limit != 0 {
                    Text(AccountsViewModel.utilizationText(balance: account.currentBalance, limit: limit))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if let pendingLine = account.pendingLine(money) {
                Text(pendingLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
