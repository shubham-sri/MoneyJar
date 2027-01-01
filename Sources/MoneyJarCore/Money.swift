import Foundation

public enum Money {
    /// While true, `format`, `compact` and `percent` give dots, the same for every amount. Only changed on the main thread, by the store.
    public nonisolated(unsafe) static var hidden = false

    /// Parses "1,50,000", "₹ 499.50" and so on. Returns nil for anything that isn't a positive amount.
    public static func parse(_ text: String) -> Paise? {
        let cleaned = text.filter { !$0.isWhitespace && $0 != "," && $0 != "₹" }
        guard cleaned.range(of: #"^[0-9]{1,10}(\.[0-9]{0,2})?$"#, options: .regularExpression) != nil else { return nil }
        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard let rupees = Int(parts[0]) else { return nil }
        let fraction = parts.count > 1 ? String(parts[1]).padding(toLength: 2, withPad: "0", startingAt: 0) : "00"
        let total = rupees * 100 + (Int(fraction) ?? 0)
        return total > 0 ? total : nil
    }

    /// For an optional amount: nothing typed, or zero, is 0. Returns nil for anything that isn't an amount.
    public static func parseOrZero(_ text: String) -> Paise? {
        text.allSatisfy { $0.isWhitespace || "₹0.".contains($0) } ? 0 : parse(text)
    }

    /// An amount to show on screen, or dots while amounts are hidden.
    public static func format(_ amount: Paise) -> String { hidden ? "₹••••" : exact(amount) }

    /// A share worked out from amounts, which would give them away.
    public static func percent(_ value: Int) -> String { hidden ? "••%" : "\(value)%" }

    /// Indian digit grouping: ₹1,50,000. Paise appear only when there are some. Shows the amount even while amounts are hidden.
    public static func exact(_ amount: Paise) -> String {
        let value = abs(amount)
        var digits = String(value / 100)
        var groups: [String] = []
        if digits.count > 3 {
            groups = [String(digits.suffix(3))]
            digits.removeLast(3)
            while digits.count > 2 {
                groups.insert(String(digits.suffix(2)), at: 0)
                digits.removeLast(2)
            }
        }
        groups.insert(digits, at: 0)
        let paise = value % 100
        return (amount < 0 ? "−₹" : "₹") + groups.joined(separator: ",") + (paise > 0 ? String(format: ".%02d", paise) : "")
    }

    /// Short form for chart axes: ₹950, ₹12K, ₹1.5L, ₹2Cr.
    public static func compact(_ amount: Paise) -> String {
        if hidden { return "₹••" }
        let rupees = Double(abs(amount)) / 100
        let (value, unit): (Double, String) = rupees >= 1e7 ? (rupees / 1e7, "Cr") : rupees >= 1e5 ? (rupees / 1e5, "L")
            : rupees >= 1e3 ? (rupees / 1e3, "K") : (rupees, "")
        var text = String(format: "%.1f", value)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return (amount < 0 ? "−₹" : "₹") + text + unit
    }

    /// Plain digits for text fields and UPI links.
    public static func plain(_ amount: Paise, alwaysDecimals: Bool = false) -> String {
        amount % 100 == 0 && !alwaysDecimals ? String(amount / 100) : String(format: "%d.%02d", amount / 100, amount % 100)
    }
}

/// The last four characters of a UTR or transaction ID.
public enum Reference {
    public static func clean(_ text: String) -> String {
        String(text.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.suffix(4)).uppercased()
    }
    public static func isValid(_ text: String) -> Bool { clean(text).count == 4 }
}

public enum UPI {
    public static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9._\-]{2,256}@[A-Za-z][A-Za-z0-9.\-]{1,64}$"#, options: .regularExpression) != nil
    }

    /// The standard UPI deep link that every UPI app reads from a QR code.
    public static func link(id: String, payee: String, amount: Paise, note: String) -> String {
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127)))
        allowed.insert(charactersIn: "-._")
        func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        // Some UPI apps reject punctuation in the note.
        let safeNote = String(note.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " ") }.prefix(40))
        var link = "upi://pay?pa=\(id)&pn=\(encode(payee))&am=\(Money.plain(amount, alwaysDecimals: true))&cu=INR"
        if !safeNote.trimmingCharacters(in: .whitespaces).isEmpty { link += "&tn=\(encode(safeNote))" }
        return link
    }
}
