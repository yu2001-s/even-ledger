import Foundation

/// Currency rules shared with the server (docs/DESIGN.md, "Money"): amounts
/// travel as decimal strings and each currency has a fixed number of minor
/// digits.
enum Currency {
    /// Currencies whose amounts have no minor unit in everyday use.
    static let zeroDecimal: Set<String> = ["TWD", "JPY", "KRW", "VND", "IDR", "CLP", "ISK", "HUF"]

    /// The currencies offered in pickers, most likely first.
    static let common: [String] = [
        "TWD", "USD", "JPY", "CNY", "HKD", "EUR", "GBP", "KRW", "SGD",
        "THB", "MYR", "VND", "PHP", "IDR", "AUD", "CAD", "NZD", "CHF",
    ]

    static let posix = Locale(identifier: "en_US_POSIX")

    static func exponent(_ code: String) -> Int {
        zeroDecimal.contains(code.uppercased()) ? 0 : 2
    }

    static func name(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forCurrencyCode: code) ?? code
    }

    /// The symbol the current locale uses, such as `NT$`, `¥` or `$`.
    static func symbol(_ code: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = code
        return formatter.currencySymbol ?? code
    }

    // MARK: Converting

    /// Parses a decimal string from the API (`"1280"`, `"-12.50"`).
    static func parseAPI(_ string: String?) -> Decimal? {
        guard let string, !string.isEmpty else { return nil }
        return Decimal(string: string, locale: posix)
    }

    /// Parses what someone typed, accepting the locale's decimal and grouping
    /// separators. Returns nil for anything that is not a plain number.
    static func parseInput(_ text: String, locale: Locale = .current) -> Decimal? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let grouping = locale.groupingSeparator ?? ","
        let decimal = locale.decimalSeparator ?? "."
        if grouping != decimal {
            cleaned = cleaned.replacingOccurrences(of: grouping, with: "")
        }
        cleaned = cleaned.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
        if decimal != "." { cleaned = cleaned.replacingOccurrences(of: decimal, with: ".") }
        let allowed = CharacterSet(charactersIn: "0123456789.")
        guard cleaned.unicodeScalars.allSatisfy(allowed.contains),
              cleaned.filter({ $0 == "." }).count <= 1,
              cleaned != "."
        else { return nil }
        return Decimal(string: cleaned, locale: posix)
    }

    /// What an amount field keeps of typed or pasted text: digits (full-width
    /// ones converted) and separators, nothing else.
    static func sanitizeInput(_ text: String, locale: Locale = .current) -> String {
        let separators = Set([".", ",", locale.decimalSeparator ?? ".", locale.groupingSeparator ?? ","])
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x30...0x39:
                result.unicodeScalars.append(scalar)
            case 0xFF10...0xFF19:
                result.unicodeScalars.append(Unicode.Scalar(scalar.value - 0xFF10 + 0x30)!)
            case 0xFF0E, 0x3002:
                result.append(locale.decimalSeparator ?? ".")
            default:
                if separators.contains(String(scalar)) { result.unicodeScalars.append(scalar) }
            }
        }
        return result
    }

    /// Number of digits after the decimal point in `value`.
    static func fractionDigits(_ value: Decimal) -> Int {
        max(0, -value.exponent)
    }

    /// Whether `value` can be expressed exactly in `code`'s minor unit.
    static func fitsMinorUnit(_ value: Decimal, _ code: String) -> Bool {
        rounded(value, code) == value
    }

    static func rounded(
        _ value: Decimal, _ code: String, mode: NSDecimalNumber.RoundingMode = .plain
    ) -> Decimal {
        var input = value
        var result = Decimal()
        NSDecimalRound(&result, &input, exponent(code), mode)
        return result
    }

    /// Integer minor units, or nil if `value` has more precision than the currency.
    static func minorUnits(_ value: Decimal, _ code: String) -> Decimal? {
        guard fitsMinorUnit(value, code) else { return nil }
        return value * pow(10, exponent(code))
    }

    static func fromMinorUnits(_ units: Decimal, _ code: String) -> Decimal {
        units / pow(10, exponent(code))
    }

    /// The decimal string the API expects, with exactly the currency's digits.
    static func apiString(_ value: Decimal, _ code: String) -> String {
        rounded(value, code).formatted(
            .number.precision(.fractionLength(exponent(code))).grouping(.never).locale(posix)
        )
    }

    /// Text for an input field: no symbol and no grouping, the locale's decimal separator.
    static func inputString(_ value: Decimal, _ code: String, locale: Locale = .current) -> String {
        let digits = min(max(fractionDigits(value), 0), exponent(code))
        return value.formatted(
            .number.precision(.fractionLength(digits)).grouping(.never).locale(locale)
        )
    }

    // MARK: Display

    /// `NT$1,280`, `¥4,200`, `$12.50`.
    static func format(
        _ value: Decimal, _ code: String, signed: Bool = false, locale: Locale = .current
    ) -> String {
        let style = Decimal.FormatStyle.Currency(code: code, locale: locale)
            .precision(.fractionLength(exponent(code)))
        if signed {
            return value.formatted(style.sign(strategy: .always()))
        }
        return value.formatted(style)
    }

    /// An exchange rate with up to six significant digits: `4.47123`, `0.00632`.
    static func formatRate(_ rate: Decimal, locale: Locale = .current) -> String {
        rate.formatted(.number.precision(.significantDigits(1...6)).locale(locale))
    }
}
