import MoneyJarCore
import MoneyJarUI
import SwiftUI

/// Appears only when reminders can't be shown.
struct ReminderNotice: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var reminders: Reminders

    var body: some View {
        if reminders.permission == .off || reminders.permission == .notAsked {
            HStack(spacing: 12) {
                Image(systemName: "bell.slash").foregroundStyle(Theme.interest)
                Text("Reminders are off, so you won't be told when a payment is due.")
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
            LabeledContent("Remind me before payments are due") {
                switch reminders.permission {
                case .allowed: Text("On")
                case .off: Button("Open System Settings") { reminders.openSystemSettings() }
                case .notAsked: Button("Turn on") { Task { await reminders.ask(thenSchedule: store.data) } }
                case .unknown: Text("Not available")
                }
            }
            Toggle("Show the name and amount in reminders", isOn: $details)
                .onChange(of: details) { store.reminders.schedule(for: store.data) }
        } header: { Text("Payment reminders") } footer: {
            Footnote("EMI reminders come 3 days before. For recurring payments, you choose when. Reminders can appear while MoneyJar is locked, so the name and amount are left out unless you turn this on.")
        }
        .task { await reminders.refresh() }
    }
}
