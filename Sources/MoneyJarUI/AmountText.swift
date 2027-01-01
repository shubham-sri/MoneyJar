import SwiftUI

/// Text that may contain amounts. While amounts are hidden, `Money` gives dots and this draws a soft pill in their place.
/// Every pill is the same length, so it says nothing about the amount.
public struct AmountText: View {
    private let text: String

    public init(_ text: String) { self.text = text }

    public var body: some View {
        if let parts = Self.parts(text) {
            if #available(iOS 18, macOS 15, *) {
                parts.reduce(Text(verbatim: "")) { $0 + Self.piece($1) }
                    .textRenderer(PillRenderer())
                    .accessibilityLabel(Self.spoken(parts))
            } else {
                Text(verbatim: text).accessibilityLabel(Self.spoken(parts))
            }
        } else {
            Text(verbatim: text)
        }
    }

    /// Splits at the dots after ₹ or before %, so the dots in "HDFC Bank ••4821" are left alone. Nil if nothing is hidden.
    private static func parts(_ text: String) -> [(text: String, hidden: Bool)]? {
        guard text.contains("•") else { return nil }
        var parts: [(text: String, hidden: Bool)] = [], rest = text[...]
        while let match = rest.range(of: "(?<=₹)•+|•+(?=%)", options: .regularExpression) {
            parts.append((String(rest[..<match.lowerBound]), false))
            parts.append((String(rest[match]), true))
            rest = rest[match.upperBound...]
        }
        guard !parts.isEmpty else { return nil }
        return parts + [(String(rest), false)]
    }

    private static func spoken(_ parts: [(text: String, hidden: Bool)]) -> String {
        parts.map { $0.hidden ? " hidden " : $0.text }.joined().replacingOccurrences(of: "₹ hidden", with: "hidden amount")
    }

    /// Zeros only hold the space, as wide as digits in the same font. They are never drawn.
    @available(iOS 18, macOS 15, *)
    private static func piece(_ part: (text: String, hidden: Bool)) -> Text {
        part.hidden ? Text(verbatim: String(repeating: "0", count: part.text.count)).customAttribute(HiddenAmount()) : Text(verbatim: part.text)
    }
}

@available(iOS 18, macOS 15, *)
private struct HiddenAmount: TextAttribute {}

@available(iOS 18, macOS 15, *)
private struct PillRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard run[HiddenAmount.self] != nil else { context.draw(run); continue }
                let bounds = run.typographicBounds
                let pill = CGRect(x: bounds.origin.x + 1, y: bounds.origin.y - bounds.ascent * 0.82, width: bounds.width - 2, height: bounds.ascent * 0.9)
                context.fill(Capsule().path(in: pill), with: .color(Theme.pill))
            }
        }
    }
}
