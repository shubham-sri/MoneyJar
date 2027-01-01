import AppIntents
import MoneyJarPhone
import SwiftUI
import UIKit

@main
struct MoneyJarPhoneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup { PhoneRoot() }
    }
}

/// Handles the menu shown when the app icon is pressed and held. Its items are in Info.plist.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickAdd.shared.pending = .init(rawValue: item.type) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        let form = QuickAdd.Form(rawValue: item.type)
        if let form { QuickAdd.shared.pending = form }
        completionHandler(form != nil)
    }
}

struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add expense"
    static let description = IntentDescription("Opens MoneyJar on a new expense, after you unlock it.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        QuickAdd.shared.pending = .expense
        return .result()
    }
}

struct AddIncomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Add income"
    static let description = IntentDescription("Opens MoneyJar on new income, after you unlock it.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        QuickAdd.shared.pending = .income
        return .result()
    }
}

struct MoneyJarShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddExpenseIntent(), phrases: ["Add expense in \(.applicationName)", "Add an expense in \(.applicationName)", "New \(.applicationName) expense"],
                    shortTitle: "Add expense", systemImageName: "cart.badge.plus")
        AppShortcut(intent: AddIncomeIntent(), phrases: ["Add income in \(.applicationName)", "New \(.applicationName) income"],
                    shortTitle: "Add income", systemImageName: "indianrupeesign.circle")
    }
}
