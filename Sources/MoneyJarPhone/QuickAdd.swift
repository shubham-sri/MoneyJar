import SwiftUI

/// A form asked for from outside the app: the icon's menu, Siri or Shortcuts. It waits here until MoneyJar is unlocked.
@MainActor
public final class QuickAdd: ObservableObject {
    public enum Form: String, Sendable { case expense, income }

    public static let shared = QuickAdd()
    @Published public var pending: Form?
    /// Forms on screen now. A new one waits for them to close, as opening it would throw away what was typed.
    @Published var openForms = 0
}
