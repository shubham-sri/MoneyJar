import AppKit
import MoneyJarCore
import MoneyJarUI
import SwiftUI
import UserNotifications

/// Hands EMI reminders to macOS, which shows them even when MoneyJar is closed or locked.
@MainActor
final class Reminders: ObservableObject {
    enum Permission { case unknown, notAsked, allowed, off }

    static let detailsKey = "remindersShowDetails"
    /// The notification service only exists for a packaged app.
    static var supported: Bool { Bundle.main.bundlePath.hasSuffix(".app") }

    @Published private(set) var permission: Permission = .unknown
    private let active: Bool

    init(active: Bool) { self.active = active && Self.supported }

    func schedule(for data: AppData) {
        guard active else { return }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        let paid = data.loans.flatMap { data.emis(for: $0) }.filter(\.isPaid).map(\.id)
        if data.loans.isEmpty { center.removeAllDeliveredNotifications() } else { center.removeDeliveredNotifications(withIdentifiers: paid) }
        // The name and amount leave the encrypted file, so they're only included if the user turns that on.
        let details = UserDefaults.standard.bool(forKey: Self.detailsKey)
        for reminder in data.emiReminders() {
            let content = UNMutableNotificationContent()
            let day = reminder.due.formatted(.dateTime.day().month(.wide))
            content.title = details ? "\(reminder.title) EMI due on \(day)" : "An EMI is due on \(day)"
            content.body = details ? "\(Money.format(reminder.amount)). Open MoneyJar to pay it or mark it as paid." : "Open MoneyJar to see it."
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            center.add(UNNotificationRequest(identifier: reminder.id, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
        Task { await refresh() }
    }

    func refresh() async {
        guard active else { return }
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: permission = .notAsked
        case .denied: permission = .off
        default: permission = .allowed
        }
    }

    /// Shows the macOS permission question the first time; afterwards it does nothing.
    func ask(thenSchedule data: AppData) async {
        guard active else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        schedule(for: data)
        await refresh()
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

/// Appears only when reminders can't be shown.
struct ReminderNotice: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var reminders: Reminders

    var body: some View {
        if reminders.permission == .off || reminders.permission == .notAsked {
            HStack(spacing: 12) {
                Image(systemName: "bell.slash").foregroundStyle(Theme.interest)
                Text("Reminders are off, so you won't be told when an EMI is due.")
                Spacer()
                if reminders.permission == .off {
                    Button("Open System Settings") { reminders.openSystemSettings() }.buttonStyle(.secondary)
                } else {
                    Button("Turn on reminders") { Task { await reminders.ask(thenSchedule: store.data) } }.buttonStyle(.secondary)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
        }
    }
}

struct ReminderSettings: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var reminders: Reminders
    @AppStorage(Reminders.detailsKey) private var details = false

    var body: some View {
        Section {
            LabeledContent("Remind me 3 days before an EMI is due") {
                switch reminders.permission {
                case .allowed: Text("On")
                case .off: Button("Open System Settings") { reminders.openSystemSettings() }
                case .notAsked: Button("Turn on") { Task { await reminders.ask(thenSchedule: store.data) } }
                case .unknown: Text("Not available")
                }
            }
            Toggle("Show the name and amount in reminders", isOn: $details)
                .onChange(of: details) { store.reminders.schedule(for: store.data) }
        } header: { Text("EMI reminders") } footer: {
            Footnote("Reminders can appear while MoneyJar is locked, so the name and amount are left out unless you turn this on.")
        }
        .task { await reminders.refresh() }
    }
}
