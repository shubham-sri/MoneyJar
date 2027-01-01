import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct RecurringView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var creating = false
    @ViewState private var editing: RecurringDue?
    @ViewState private var paying: RecurringDue?

    var body: some View {
        Page(title: "Recurring") {
            Button { creating = true } label: { Label("New payment", systemImage: "plus") }.buttonStyle(.primary)
        } content: {
            if store.data.recurring.isEmpty {
                EmptyPanel(symbol: "repeat", title: "Payments that come back",
                           message: "Add your rent, cook, maid or subscriptions. You'll get a reminder before each one, and can record it in a click.",
                           button: "Add a payment") { creating = true }
            } else {
                let month = store.data.recurring(dueInMonthOf: Date())
                let next = store.data.recurring.map { store.data.nextDue(for: $0) }.sorted { $0.due < $1.due }
                VStack(spacing: 16) {
                    ReminderNotice(reminders: store.reminders)
                    Card {
                        HStack(alignment: .top) {
                            Figure(label: "Due this month", value: Money.format(month.reduce(0) { $0 + $1.amount }))
                            Figure(label: "Left to pay this month", value: Money.format(month.filter { !$0.isPaid }.reduce(0) { $0 + $1.amount }))
                            Figure(label: "In an average month", value: Money.format(store.data.recurring.reduce(0) { $0 + $1.monthlyCost }))
                        }
                    }
                    Card {
                        VStack(spacing: 0) {
                            ForEach(next) { item in
                                if item.id != next.first?.id { Divider() }
                                RecurringRow(item: item, pay: { paying = item }) { editing = item }
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $creating) { RecurringEditor(item: nil) }
        .sheet(item: $editing) { RecurringEditor(item: $0) }
        .sheet(item: $paying) { PayRecurringSheet(item: $0) }
    }
}

struct RecurringRow: View {
    @EnvironmentObject private var store: AppStore
    let item: RecurringDue
    let pay: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: item.recurring.categoryID == nil ? "repeat" : Theme.categoryIcon(store.data.categoryName(item.recurring.categoryID)))
                        .frame(width: 34, height: 34).background(Theme.well, in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.recurring.name).fontWeight(.medium).lineLimit(1)
                        Text([item.recurring.every.title, store.data.account(item.recurring.accountID).map { "from \($0.title)" }].compactMap { $0 }.joined(separator: ", "))
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    DueStatusLabel(item: item).font(.callout)
                    AmountText(Money.format(item.amount)).fontWeight(.semibold).monospacedDigit().frame(width: 110, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Edit")
            Group {
                if !item.isPaid { Button("Mark as paid", action: pay).buttonStyle(.secondary) } else { Color.clear.frame(height: 34) }
            }
            .frame(width: 122, alignment: .trailing)
        }
        .padding(.vertical, 9)
    }
}

/// The Overview card: what's due in the chosen month, plus anything late from before.
struct RecurringMonthCard: View {
    @EnvironmentObject private var store: AppStore
    let month: Date
    @ViewState private var paying: RecurringDue?
    @ViewState private var editing: RecurringDue?

    var body: some View {
        let calendar = Calendar.current
        let due = store.data.recurring(dueInMonthOf: month)
        let extra = calendar.isDate(month, equalTo: Date(), toGranularity: .month)
            ? store.data.recurringNeedingAttention().filter { !calendar.isDate($0.due, equalTo: month, toGranularity: .month) } : []
        let list = (extra + due).sorted { $0.due < $1.due }
        Card(title: "Recurring payments", detail: due.monthSummary(month)) {
            if !list.isEmpty {
                VStack(spacing: 0) {
                    ForEach(list) { item in
                        Divider()
                        RecurringRow(item: item, pay: { paying = item }) { editing = store.data.nextDue(for: item.recurring) }
                    }
                }
            }
            Button("See all recurring payments") { store.section = .recurring }.buttonStyle(.textLink)
        }
        .sheet(item: $paying) { PayRecurringSheet(item: $0) }
        .sheet(item: $editing) { RecurringEditor(item: $0) }
    }
}

struct PayRecurringSheet: View {
    @EnvironmentObject private var store: AppStore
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

    private var ready: Bool { Money.parse(amount) != nil && (reference.isEmpty || Reference.isValid(reference)) }

    var body: some View {
        SheetFrame(title: "Mark \(item.recurring.name) as paid",
                   buttons: SheetButtons(confirm: "Mark as paid", disabled: !ready, cancel: { dismiss() }, action: save)) {
            HStack {
                Text("Due \(item.due.formatted(.dateTime.day().month(.wide).year()))").foregroundStyle(.secondary)
                Spacer()
                Button("Skip this one") { if store.update({ $0.skipRecurring(item) }) { dismiss() } }.buttonStyle(.textLink)
                    .help("Move on to the next one without recording an expense")
            }
            BigAmountField(text: $amount, autofocus: false)
            if let paid = Money.parse(amount), paid != item.recurring.amount {
                Footnote("Only this payment changes. The next one stays \(Money.format(item.recurring.amount)).").font(.callout)
            }
            Field(label: "Paid from") { AccountChips(selection: $accountID) }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Paid on") {
                    DatePicker("Paid on", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().controlSize(.large).frame(height: 36)
                }
                Field(label: "Last 4 of UTR or transaction ID", hint: "Optional") { ReferenceBox(text: $reference) }
            }
            Footnote("This adds an expense to Transactions. MoneyJar doesn't send the money.").font(.callout)
        }
    }

    private func save() {
        guard ready, let paise = Money.parse(amount) else { return }
        if store.update({ $0.payRecurring(item, amount: paise, date: date, accountID: accountID, reference: reference.isEmpty ? nil : reference) }) { dismiss() }
    }
}

struct RecurringEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// The next time it's due, or nil for a new one.
    let item: RecurringDue?
    @ViewState private var name: String
    @ViewState private var amount: String
    @ViewState private var every: Recurring.Every
    @ViewState private var nextDue: Date
    @ViewState private var remindDays: Int?
    @ViewState private var categoryID: UUID?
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
        SheetFrame(title: item == nil ? "New recurring payment" : "Edit recurring payment", width: 580,
                   buttons: SheetButtons(confirm: item == nil ? "Add payment" : "Save", disabled: title.isEmpty || Money.parse(amount) == nil,
                                         delete: item == nil ? nil : { confirmDelete = true }, cancel: { dismiss() }, action: save)) {
            BigAmountField(text: $amount, autofocus: item == nil)
            Field(label: "What it's for") {
                TextBox(label: "What it's for", text: $name, prompt: "Rent")
                if item == nil {
                    FlowLayout {
                        ForEach(Recurring.suggestions, id: \.name) { idea in
                            Chip(title: idea.name, selected: title == idea.name) {
                                name = idea.name
                                categoryID = store.data.categories.first { $0.name == idea.category }?.id
                            }
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Repeats") {
                    Picker("Repeats", selection: $every) { ForEach(Recurring.Every.allCases) { Text($0.title).tag($0) } }.labelsHidden().frame(height: 36)
                }
                Field(label: "Next due") {
                    DatePicker("Next due", selection: $nextDue, in: Recurring.earliestDue(item?.due)..., displayedComponents: .date)
                        .labelsHidden().controlSize(.large).frame(height: 36)
                }
                Field(label: "Remind me") {
                    Picker("Remind me", selection: $remindDays) {
                        ForEach(Recurring.reminderChoices, id: \.self) { Text(Recurring.reminderTitle($0)).tag($0) }
                    }
                    .labelsHidden().frame(height: 36)
                }
            }
            Field(label: "Category") {
                NameChips(addTitle: "New category", items: store.data.categories, symbol: Theme.categoryIcon, selection: $categoryID) { name in
                    var id: UUID?
                    return store.update { id = AppData.addName(name, to: &$0.categories) } ? id : nil
                }
            }
            Field(label: "Paid from") { AccountChips(selection: $accountID) }
        }
        .confirmationDialog("Delete “\(item?.recurring.name ?? "")”?", isPresented: $confirmDelete) {
            Button("Delete payment", role: .destructive) { if let item, store.update({ $0.deleteRecurring(item.recurring.id) }) { dismiss() } }
        } message: { Text("It won't be due any more. Payments already in Transactions are kept.") }
    }

    private func save() {
        guard let paise = Money.parse(amount), !title.isEmpty else { return }
        let saved = store.update {
            $0.saveRecurring(item, name: title, amount: paise, every: every, nextDue: nextDue, remindDays: remindDays, categoryID: categoryID, accountID: accountID)
        }
        guard saved else { return }
        let data = store.data, reminders = store.reminders
        if remindDays != nil { Task { await reminders.ask(thenSchedule: data) } }
        dismiss()
    }
}
