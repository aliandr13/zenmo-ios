import SwiftUI

struct RootView: View {
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        if auth.isRestoring {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if auth.isAuthenticated {
            MainTabView()
        } else if let restoreError = auth.restoreError {
            RestoreErrorView(message: restoreError)
        } else {
            LoginView()
        }
    }
}

/// The saved session could not be checked at launch (offline, server error): retry, or log out and start over.
private struct RestoreErrorView: View {
    @EnvironmentObject private var auth: AuthStore
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("Can't reach Zenmo", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Retry") {
                Task { await auth.retryRestore() }
            }
            .buttonStyle(.borderedProminent)
            Button("Log out", role: .destructive) {
                Task { await auth.logout() }
            }
        }
    }
}

private struct MainTabView: View {
    var body: some View {
        TabView {
            NavigationStack {
                Text("Dashboard — coming soon")
                    .navigationTitle("Dashboard")
            }
            .tabItem { Label("Dashboard", systemImage: "chart.bar.fill") }

            NavigationStack {
                AccountsView()
            }
            .tabItem { Label("Accounts", systemImage: "creditcard.fill") }

            NavigationStack {
                TransactionsView()
            }
            .tabItem { Label("Transactions", systemImage: "arrow.left.arrow.right") }

            NavigationStack {
                Text("Categories — coming soon")
                    .navigationTitle("Categories")
            }
            .tabItem { Label("Categories", systemImage: "tag.fill") }

            NavigationStack {
                SettingsView()
                    .navigationTitle("Settings")
            }
            .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        List {
            if let user = auth.currentUser {
                Section("Account") {
                    LabeledContent("Email", value: user.email)
                }
            }
            Section {
                Button("Log out", role: .destructive) {
                    Task { await auth.logout() }
                }
            }
        }
    }
}
