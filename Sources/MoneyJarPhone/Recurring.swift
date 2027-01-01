import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct RecurringRow: View {
    @EnvironmentObject private var store: PhoneStore
    let item: RecurringDue
    let pay: () -> Void
    let open: () -> Void

    var body: some View {
        HStack {
            Button(action: open) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.recurring.name).fontWeight(.medium).lineLimit(1)
                        Text(item.isPaid ? "Paid" : item.dueText).font(.subheadline)
                            .foregroundStyle(item.isPaid ? Theme.accent : item.status() == .overdue ? Theme.spent : .secondary)
                    }
                    Spacer()
                    AmountText(Money.format(item.amount)).monospacedDigit().fontWeight(.medium)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint("Edit")
            if !item.isPaid { Button("Mark paid", action: pay).buttonStyle(.bordered) }
        }
    }
}

/// The Overview card: what's due in the chosen month, plus anything late from before.
struct RecurringMonthCard: View {
    @EnvironmentObject private var store: PhoneStore
    let month: Date
    @ViewState private var paying: RecurringDue?
    @ViewState private var editing: RecurringDue?

    var body: some View {
        let calendar = Calendar.current
        let due = store.data.recurring(dueInMonthOf: month)
        let extra = calendar.isDate(month, equalTo: Date(), toGranularity: .month)
            ? store.data.recurringNeedingAttention().filter { !calendar.isDate($0.due, equalTo: month, toGranularity: .month) } : []
        Card(title: "Recurring payments", detail: due.monthSummary(month)) {
            ForEach((extra + due).sorted { $0.due < $1.due }) { item in
                Divider()
                RecurringRow(item: item, pay: { paying = item }) { editing = store.data.nextDue(for: item.recurring) }
            }
        }
        .sheet(item: $paying) { PayRecurringForm(item: $0) }
        .sheet(item: $editing) { RecurringForm(item: $0) }
    }
}

struct PayRecurringForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let item: RecurringDue
    @ViewState private var amount: String
    @ViewState private var date = Date()
    @ViewState private var accountID: UUID?
    @ViewState private var reference = ""

    init(item: RecurringDue) {
        self.item = item
        _amount = ViewState(initialValue: Money.plain(item.recurring.amount))
        _accountID = ViewState(initialValue: item.recurring.accountID)
    }

    var body: some View {
        FormSheet(title: "Mark as paid", confirm: "Save", disabled: Money.parse(amount) == nil || !ReferenceField.isFine(reference), action: {
            guard let paise = Money.parse(amount) else { return false }
            return store.update { $0.payRecurring(item, amount: paise, date: date, accountID: accountID, reference: reference.isEmpty ? nil : reference) }
        }) {
            Section { AmountField(text: $amount) } footer: {
                Text("\(item.recurring.name), due \(item.due.formatted(.dateTime.day().month(.wide).year())). Changing the amount changes only this payment.")
            }
            Section {
                AccountPicker(title: "Paid from", selection: $accountID)
                DatePicker("Paid on", selection: $date, in: ...Date(), displayedComponents: .date)
                ReferenceField(text: $reference)
            } footer: { Text("This adds an expense to Transactions. MoneyJar doesn't send the money.") }
            Section { Button("Skip this one") { if store.update({ $0.skipRecurring(item) }) { dismiss() } } } footer: {
                Text("Moves on to the next one without recording an expense.")
            }
        }
    }
}

struct RecurringForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    /// The next time it's due, or nil for a new one.
    let item: RecurringDue?
    @ViewState private var name: String
    @ViewState private var amount: String
    @ViewState private var every: Recurring.Every
    @ViewState private var nextDue: Date
    @ViewState private var remindDays: Int?
    @ViewState private var categoryID: UUID?
    @ViewState private var newCategory = ""
    @ViewState private var accountID: UUID?
    @ViewState private var confirmDelete = false

    init(item: RecurringDue?) {
        self.item = item
        let r = item?.recurring
        _name = ViewState(initialValue: r?.name ?? "")
        _amount = ViewState(initialValue: r.map { Money.plain($0.amount) } ?? "")
        _every = ViewState(initialValue: r?.every ?? .month)
        _nextDue = ViewState(initialValue: item?.due ?? Date())
        _remindDays = ViewState(initialValue: r == nil ? 1 : r?.remindDays)
        _categoryID = ViewState(initialValue: r?.categoryID)
        _accountID = ViewState(initialValue: r?.accountID)
    }

    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        FormSheet(title: item == nil ? "New payment" : "Edit payment", confirm: item == nil ? "Add" : "Save",
                  disabled: title.isEmpty || Money.parse(amount) == nil, action: save) {
            Section { AmountField(text: $amount) }
            Section {
                HStack {
                    TextField("What it's for", text: $name, prompt: Text("Rent, cook, maid…"))
                    if item == nil {
                        Menu("Choose") {
                            ForEach(Recurring.suggestions, id: \.name) { idea in
                                Button(idea.name) {
                                    name = idea.name
                                    categoryID = store.data.categories.first { $0.name == idea.category }?.id
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
                NamePicker(title: "Category", items: store.data.categories, selection: $categoryID, newName: $newCategory)
                AccountPicker(title: "Paid from", selection: $accountID)
            }
            Section {
                Picker("Repeats", selection: $every) { ForEach(Recurring.Every.allCases) { Text($0.title).tag($0) } }
                DatePicker("Next due", selection: $nextDue, in: Recurring.earliestDue(item?.due)..., displayedComponents: .date)
                Picker("Remind me", selection: $remindDays) {
                    ForEach(Recurring.reminderChoices, id: \.self) { Text(Recurring.reminderTitle($0)).tag($0) }
                }
            } footer: { Text(remindDays == nil ? "No reminder." : "Reminders come at 9 in the morning.") }
            if item != nil { Button("Delete payment", role: .destructive) { confirmDelete = true }.foregroundStyle(Theme.spent) }
        }
        .confirmationDialog("Delete “\(item?.recurring.name ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete payment", role: .destructive) { if let item, store.update({ $0.deleteRecurring(item.recurring.id) }) { dismiss() } }
        } message: { Text("It won't be due any more. Payments already in Transactions are kept.") }
    }

    private func save() -> Bool {
        guard let paise = Money.parse(amount), !title.isEmpty else { return false }
        let saved = store.update { d in
            let category = AppData.addName(newCategory, to: &d.categories) ?? categoryID
            d.saveRecurring(item, name: title, amount: paise, every: every, nextDue: nextDue, remindDays: remindDays, categoryID: category, accountID: accountID)
        }
        if saved, remindDays != nil { store.askForReminders() }
        return saved
    }
}

struct ReminderSection: View {
    @EnvironmentObject private var store: PhoneStore
    @ObservedObject var reminders: Reminders
    @AppStorage(Reminders.detailsKey) private var details = false

    var body: some View {
        Section {
            LabeledContent("Payment reminders") {
                switch reminders.permission {
                case .allowed: Text("On")
                case .off: Button("Open Settings") { reminders.openSystemSettings() }
                case .notAsked: Button("Turn on") { store.askForReminders() }
                case .unknown: Text("Not available")
                }
            }
            Toggle("Show name and amount", isOn: $details).onChange(of: details) { store.scheduleReminders() }
        } header: { Text("Reminders") } footer: {
            Text("For \(store.hiddenEMIs.all ? "" : "EMIs and ")recurring payments. Reminders can appear while MoneyJar is locked, so the name and amount are left out unless you turn this on.")
        }
        .task { await reminders.refresh() }
    }
}
