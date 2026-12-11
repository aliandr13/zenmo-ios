# Zenmo iOS

Native iOS client for [Zenmo](https://zenmo.fyi) — a personal finance tracker with accounts, transactions, and categories.

## Requirements

- Xcode 16+
- iOS 17+ simulator or device
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Getting started

```bash
brew install xcodegen
git clone <repo>
cd zenmo-ios
xcodegen generate
open ZenmoApp.xcodeproj
```

`project.yml` is the XcodeGen spec — the `.xcodeproj` is generated and not committed.

## Tests and lint

```bash
brew install swiftlint
swiftlint lint --strict      # SwiftLint rules in .swiftlint.yml (CI fails on any warning)

xcodegen generate
xcodebuild test -project ZenmoApp.xcodeproj -scheme ZenmoApp \
  -destination 'platform=iOS Simulator,name=<an installed iPhone>' CODE_SIGNING_ALLOWED=NO
```

Or press ⌘U in Xcode. Unit tests use [Swift Testing](https://developer.apple.com/xcode/swift-testing/) and live in
`Tests/`: JSON decoding of the API types, and `APIClient` against a stubbed server (`Tests/Support/StubServer.swift`,
a `URLProtocol`) — error mapping, refresh and retry on 401, single-flight refresh, session generations.

If `xcodebuild` or `swiftlint` says the active developer directory is the Command Line Tools, run
`sudo xcode-select -s /Applications/Xcode.app` (or prefix the command with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`).

CI (`.github/workflows/ci.yml`) runs SwiftLint and the tests on every pull request and on `main`, compiles a Debug
build for a generic iPhone (device-only code; no device or signing needed), and fails when the
line coverage of the non-view code is below 90%. To check it locally, run the tests with
`-resultBundlePath TestResults.xcresult`, then `scripts/coverage-check.sh TestResults.xcresult`.

## Project structure

```
Sources/
├── ZenmoApp.swift                # App entry point
├── Models/
│   └── APITypes.swift            # Codable types mirroring the REST API
├── API/
│   ├── APIClient.swift           # URLSession wrapper, JWT refresh, actor-isolated
│   ├── AuthAPI.swift             # login / register / me
│   ├── AccountsAPI.swift         # accounts endpoints
│   ├── TransactionsAPI.swift     # transactions endpoints (paged list, create, update, delete)
│   ├── TransfersAPI.swift        # transfers between accounts (create, update, delete both sides)
│   └── CategoriesAPI.swift       # categories endpoints
├── Auth/
│   ├── AuthStore.swift           # Session state (@MainActor ObservableObject)
│   └── KeychainService.swift     # TokenStore protocol + token persistence in the Keychain
└── Screens/
    ├── RootView.swift            # Auth gate → TabView (+ Settings tab)
    ├── Login/
    ├── Register/
    ├── Accounts/
    │   ├── AccountsView.swift
    │   └── AccountsViewModel.swift   # load, grouping by type, credit utilization
    └── Transactions/
        ├── TransactionsView.swift
        ├── TransactionsViewModel.swift # paged list, filter, delete, save
        ├── TransactionFormView.swift # add / edit form: Expense / Income / Transfer
        ├── TxnFormValues.swift       # form values: prefill, validation, requests; dates; amount text
        └── TxnKind.swift             # form type, amount sign, account choices, row label
Tests/
├── APITypesDecodingTests.swift   # API JSON decoding/encoding (accounts, money, auth)
├── TransactionTypesTests.swift   # transaction and transfer JSON
├── TxnKindTests.swift            # transaction type, account choices, labels
├── TxnFormValuesTests.swift      # editing: prefill, validation, requests
├── APIClientTests.swift          # APIClient against a stubbed server
├── AuthStoreTests.swift          # session restore, login / register, logout, expiry
├── AccountsViewModelTests.swift  # accounts list, credit utilization
├── TransactionsViewModelTests.swift # paging, filter, delete, save
├── EndpointsTests.swift          # method and path of every endpoint wrapper
├── KeychainServiceTests.swift    # Keychain round trip (skipped in unsigned builds)
├── AppHostTests.swift            # the app hosting the tests stays idle
└── Support/                      # URLProtocol stub, in-memory TokenStore, serialized parent suite
scripts/
└── coverage-check.sh             # CI coverage gate (non-view code ≥ 90%)
```

## API

Points to `http://localhost:8080` in debug builds on the simulator and `https://zenmo.fyi` in release. Change
`baseURL` in `APIClient.swift` if needed.

### Debug builds on a real device

On a phone, `localhost` is the phone itself, so a Debug device build reaches the back end on your Mac by its Bonjour
name. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` (git-ignored), set your `DEVELOPMENT_TEAM` and
`ZENMO_DEV_HOST` (`scutil --get LocalHostName` + `.local`), then run `xcodegen generate`. The phone and the Mac must be
on the same network, and iOS asks once to allow local network access. Release builds don't use any of this.

## Features

- **Login / Register** — email + password; tokens are stored in the Keychain so the session survives app restarts.
- **Accounts** — accounts grouped into *Credit*, *Checking & Cash*, and *Savings* sections, showing current
  balance and, for credit cards with a limit, utilization. Pull to refresh.
- **Transactions** — infinite-scroll list (loads the next page as you scroll), pull to refresh, swipe to delete,
  and an *Add transaction* form with a type: **Expense** (default), **Income** or **Transfer** — the last type used is
  preselected next time. Expense/Income: account, category, transaction date, amount, optional description, status,
  posted date for Posted, merchant. The amount is entered positive and its sign comes from the type; the currency is
  the account's. Posted transactions update the account balance on the server.
- **Transfers** — *Transfer* moves money between two active accounts in the same currency (From / To; no category or
  merchant), e.g. paying a credit card from checking. Each side shows in the list as "⇄ To …" / "From …"; swiping to
  delete either side deletes the whole transfer.
- **Edit** — tap a row to edit it, e.g. to mark a pending transaction as posted (the balance follows on the server).
  A transaction can switch between Expense and Income; a transfer stays a transfer and editing either side changes
  both. Archived accounts the row already uses stay selectable. A transfer whose other account was deleted can only
  be deleted. The form also has a *Delete* button.
- **Settings** — shows the signed-in email and a *Log out* button (also revokes the session on the server).

## Status

| Screen       | Status  |
|--------------|---------|
| Login        | Done    |
| Register     | Done    |
| Accounts     | Done (read-only list) |
| Transactions | Done (list, add incl. transfers, edit, delete) |
| Settings     | Done    |
| Dashboard    | Planned (placeholder tab) |
| Categories   | Planned (placeholder tab; categories are already loaded for the transaction form) |
