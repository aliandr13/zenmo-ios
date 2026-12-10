import Foundation

@MainActor
final class TransactionsViewModel: ObservableObject {
    @Published var transactions: [TxnResponse] = []
    /// All accounts, archived included (old transactions still show their names), in picker order.
    @Published var accounts: [AccountResponse] = []
    @Published var categories: [CategoryResponse] = []
    @Published var isLoading = true
    @Published var isLoadingMore = false
    @Published var errorMessage: String?
    @Published var selectedAccountId: String?
    /// Type of the last transaction added; a new form starts with it, so several transfers can be entered in a row.
    var lastAddedKind: TxnKind = .expense

    private var currentPage = 0
    private var isLastPage = false
    private let pageSize = 20
    private let client: APIClient

    init(client: APIClient = .shared) {
        self.client = client
    }

    func accountName(for id: String) -> String {
        accounts.first { $0.id == id }?.pickerLabel ?? "Unknown account"
    }

    /// "To AmEx - Credit" / "From Checking - Checking" for a transfer leg, `nil` for a plain transaction.
    func transferLabel(for txn: TxnResponse) -> String? {
        txn.transferLabel(counterpartLabel: txn.counterpartAccountId.map(accountName(for:)))
    }

    func categoryName(for id: String?) -> String? {
        guard let id else { return nil }
        return categories.first { $0.id == id }?.name
    }

    func loadInitial() async {
        isLoading = true
        errorMessage = nil
        do {
            async let accountsResult = AccountsAPI.list(client: client)
            async let categoriesResult = CategoriesAPI.list(client: client)
            accounts = try await accountsResult.sortedForPicker()
            categories = try await categoriesResult
        } catch {
            // Filters and labels are best-effort; the transaction list below still loads.
        }
        await reload()
        isLoading = false
    }

    func reload() async {
        currentPage = 0
        isLastPage = false
        do {
            let page = try await fetchPage(0)
            transactions = page.content
            isLastPage = page.last
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMoreIfNeeded(currentItem: TxnResponse) async {
        guard currentItem.id == transactions.last?.id, !isLastPage, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let nextPage = currentPage + 1
            let page = try await fetchPage(nextPage)
            transactions.append(contentsOf: page.content)
            currentPage = nextPage
            isLastPage = page.last
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Swipe-to-delete: an error is shown above the list.
    func delete(_ txn: TxnResponse) async {
        do {
            try await performDelete(txn)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Deletes a transaction; for a transfer leg, the whole transfer (both legs) via the transfer endpoint, since
    /// the transaction endpoint rejects a leg with 409.
    func performDelete(_ txn: TxnResponse) async throws {
        if let transferId = txn.transferId {
            try await TransfersAPI.delete(id: transferId, client: client)
            transactions.removeAll { $0.transferId == transferId }
        } else {
            try await TransactionsAPI.delete(id: txn.id, client: client)
            transactions.removeAll { $0.id == txn.id }
        }
    }

    /// Creates a row, or updates the edited one (a transfer leg through its transfer, which changes both sides). A new
    /// row's type becomes the default of the next new form.
    func save(_ values: TxnFormValues, magnitude: Decimal, currency: String, editing: TxnResponse?) async throws {
        if values.kind == .transfer {
            let request = values.transferRequest(amount: magnitude)
            if let transferId = editing?.transferId {
                _ = try await TransfersAPI.update(id: transferId, request, client: client)
            } else {
                _ = try await TransfersAPI.create(request, client: client)
            }
        } else {
            let request = values.transactionRequest(magnitude: magnitude, currency: currency)
            if let editing {
                _ = try await TransactionsAPI.update(id: editing.id, request, client: client)
            } else {
                _ = try await TransactionsAPI.create(request, client: client)
            }
        }
        if editing == nil {
            lastAddedKind = values.kind
        }
    }

    private func fetchPage(_ page: Int) async throws -> PageTxnResponse {
        try await TransactionsAPI.list(accountId: selectedAccountId, page: page, size: pageSize, client: client)
    }
}
