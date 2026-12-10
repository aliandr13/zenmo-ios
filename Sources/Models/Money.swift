import Foundation

/// One currency formatter, reused for several amounts (e.g. all amounts of one account row).
/// The zero check uses this formatter's fraction digits, so it always agrees with what `string(_:)` displays.
struct MoneyFormat {
    private let formatter: NumberFormatter
    private let currency: String

    init(currency: String, locale: Locale = .current) {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        // Halves away from zero, as `NSDecimalRound(.plain)` in `isZero` and the web's Intl formatting
        // (the default, half-even, would show 0.005 USD as "$0.00" while the zero check says it isn't zero).
        formatter.roundingMode = .halfUp
        self.formatter = formatter
        self.currency = currency
    }

    /// Currency string, e.g. "$1,234.56"; "<amount> <currency>" if the formatter fails.
    func string(_ amount: Decimal) -> String {
        formatter.string(from: amount as NSDecimalNumber) ?? "\(amount) \(currency)"
    }

    /// `true` when the amount shows as zero (rounded to the currency's minor units, e.g. 0.004 USD → $0.00),
    /// so a sign or a "pending" line isn't shown for an amount that displays as nothing.
    func isZero(_ amount: Decimal) -> Bool {
        var value = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, formatter.maximumFractionDigits, .plain)
        return rounded == 0
    }
}

extension Decimal {
    /// One-off `MoneyFormat.string(_:)`; use a `MoneyFormat` when formatting several amounts.
    func formattedMoney(currency: String, locale: Locale = .current) -> String {
        MoneyFormat(currency: currency, locale: locale).string(self)
    }

    /// One-off `MoneyFormat.isZero(_:)`.
    func isZeroWhenRounded(currency: String) -> Bool {
        MoneyFormat(currency: currency).isZero(self)
    }
}
