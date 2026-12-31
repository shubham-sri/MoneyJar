import Foundation

public enum PINRule {
    public static func isValid(_ pin: String) -> Bool { (6...12).contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber } }
    public static func isWeak(_ pin: String) -> Bool {
        let d = pin.compactMap(\.wholeNumberValue)
        let steps = Set(zip(d, d.dropFirst()).map { $1 - $0 })
        return steps.count == 1 && [0, 1, -1].contains(steps.first!)
    }
    public static func problem(pin: String, again: String) -> String? {
        if pin.isEmpty { return nil }
        if !isValid(pin) { return "Use 6 to 12 digits." }
        if isWeak(pin) { return "That's too easy to guess. Avoid runs like 123456 or 111111." }
        if !again.isEmpty && again != pin { return "The two PINs don't match." }
        return nil
    }
}
