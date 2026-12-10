import Foundation

@MainActor
final class AccountsViewModel: ObservableObject {
    @Published var accounts: [AccountResponse] = []
    @Published var isLoading = true
    @Published var errorMessage: String?

    private let client: APIClient

    init(client: APIClient = .shared) {
        self.client = client
    }

    var creditAccounts: [AccountResponse] {
        accounts.filter { $0.type == .credit }
    }

    var checkingAndCashAccounts: [AccountResponse] {
        accounts.filter { $0.type == .checking || $0.type == .cash }
    }

    var savingsAccounts: [AccountResponse] {
        accounts.filter { $0.type == .savings }
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        do {
            accounts = try await AccountsAPI.list(client: client)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// A credit card's used share of its limit, e.g. "20%". Credit balances are negative when money is owed (-200 =
    /// 200 owed), so owed = -balance.
    nonisolated static func utilizationText(balance: Decimal, limit: Decimal, locale: Locale = .current) -> String {
        let ratio = (-balance / limit) as NSDecimalNumber
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 1
        return formatter.string(from: ratio) ?? "—"
    }
}
