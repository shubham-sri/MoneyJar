import MoneyJarCore
import SwiftUI
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Hands reminders for EMIs and recurring payments to the system, which shows them even when MoneyJar is closed or locked.
@MainActor
public final class Reminders: ObservableObject {
    public enum Permission { case unknown, notAsked, allowed, off }

    public static let detailsKey = "remindersShowDetails"
    /// The notification service only exists for a packaged app.
    public static var supported: Bool { Bundle.main.bundlePath.hasSuffix(".app") }

    @Published public private(set) var permission: Permission = .unknown
    private let active: Bool

    public init(active: Bool) { self.active = active && Self.supported }

    public func schedule(for data: AppData) {
        guard active else { return }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        let done = data.loans.flatMap { data.emis(for: $0) }.filter(\.isPaid).map(\.id)
            + data.expenses.compactMap { $0.recurring.map { RecurringDue.id($0.recurringID, $0.number) } }
            + data.recurring.flatMap { item in item.skipped.map { RecurringDue.id(item.id, $0) } }
        if data.loans.isEmpty && data.recurring.isEmpty { center.removeAllDeliveredNotifications() } else { center.removeDeliveredNotifications(withIdentifiers: done) }
        // The name and amount leave the encrypted file, so they're only included if the user turns that on.
        let details = UserDefaults.standard.bool(forKey: Self.detailsKey)
        for reminder in data.paymentReminders() {
            let content = UNMutableNotificationContent()
            let day = reminder.due.formatted(.dateTime.day().month(.wide))
            content.title = details ? "\(reminder.title)\(reminder.isEMI ? " EMI" : "") due on \(day)" : "\(reminder.isEMI ? "An EMI" : "A payment") is due on \(day)"
            content.body = details ? "\(Money.exact(reminder.amount)). Open MoneyJar to mark it as paid." : "Open MoneyJar to see it."
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            center.add(UNNotificationRequest(identifier: reminder.id, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
        Task { await refresh() }
    }

    public func refresh() async {
        guard active else { return }
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: permission = .notAsked
        case .denied: permission = .off
        default: permission = .allowed
        }
    }

    /// Shows the system's permission question the first time; afterwards it does nothing.
    public func ask(thenSchedule data: AppData) async {
        guard active else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        schedule(for: data)
        await refresh()
    }

    public func openSystemSettings() {
        #if os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
        #else
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
        #endif
    }
}
