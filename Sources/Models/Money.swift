import Foundation

extension Decimal {
    /// Currency string in the user's locale, e.g. "$1,234.56"; "<amount> <currency>" if the formatter fails.
    func formattedMoney(currency: String, locale: Locale = .current) -> String {
        let formatter = Self.currencyFormatter(currency: currency, locale: locale)
        return formatter.string(from: self as NSDecimalNumber) ?? "\(self) \(currency)"
    }

    /// `true` when the amount shows as zero in `currency` (rounded to its minor units, e.g. 0.004 USD → $0.00),
    /// so a sign or a "pending" line isn't shown for an amount that displays as nothing.
    func isZeroWhenRounded(currency: String) -> Bool {
        let digits = Self.currencyFormatter(currency: currency, locale: Locale(identifier: "en_US_POSIX"))
            .maximumFractionDigits
        var value = self
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, digits, .plain)
        return rounded == 0
    }

    private static func currencyFormatter(currency: String, locale: Locale) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        // Halves away from zero, as `NSDecimalRound(.plain)` in `isZeroWhenRounded` and the web's Intl formatting
        // (the default, half-even, would show 0.005 USD as "$0.00" while the zero check says it isn't zero).
        formatter.roundingMode = .halfUp
        return formatter
    }
}
