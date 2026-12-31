import MoneyJarCore
import MoneyJarUI
import SwiftUI

enum Composer: Identifiable {
    case new(isIncome: Bool), expense(Expense), income(Income)
    var id: String {
        switch self {
        case .new(let isIncome): "new \(isIncome)"
        case .expense(let e): e.id.uuidString
        case .income(let i): i.id.uuidString
        }
    }
}

struct TransactionsScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var month = Date()
    @ViewState private var search = ""
    @ViewState private var composer: Composer?

    private struct Row: Identifiable {
        let id: UUID, date: Date, title: String, detail: String, symbol: String, amount: Paise, isIncome: Bool
        /// nil for money put in a jar, which is changed from the jar.
        let composer: Composer?
    }

    private var rows: [Row] {
        let d = store.data
        func join(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: ", ") }
        let spent = d.expenses(inMonthOf: month).map { e in
            let name = d.categoryName(e.categoryID)
            return Row(id: e.id, date: e.date, title: e.note.isEmpty ? name : e.note, detail: join([e.note.isEmpty ? nil : name, d.account(e.accountID)?.title]),
                       symbol: Theme.categoryIcon(name), amount: e.amount, isIncome: false, composer: .expense(e))
        }
        let received = d.incomes(inMonthOf: month).map { i in
            let name = d.sourceName(i.sourceID)
            return Row(id: i.id, date: i.date, title: i.note.isEmpty ? name : i.note, detail: join([i.note.isEmpty ? nil : name, d.account(i.accountID)?.title]),
                       symbol: "arrow.down.left", amount: i.amount, isIncome: true, composer: .income(i))
        }
        let moved = d.selfTransfers(inMonthOf: month).map { t in
            Row(id: t.id, date: t.date, title: "Self transfer", detail: join([d.jars.first { $0.id == t.jarID }.map { "to \($0.name)" }, d.account(t.accountID).map { "from \($0.title)" }]),
                symbol: "arrow.left.arrow.right", amount: t.amount, isIncome: false, composer: nil)
        }
        return (spent + received + moved)
            .filter { search.isEmpty || [$0.title, $0.detail, Money.format($0.amount), Money.plain($0.amount)].contains { $0.localizedCaseInsensitiveContains(search) } }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        let list = rows
        let days = Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
        NavigationStack {
            List {
                Section { MonthBar(month: $month) }
                if list.isEmpty {
                    Text(search.isEmpty ? "Nothing recorded in \(month.formatted(.dateTime.month(.wide)))." : "Nothing matches.").foregroundStyle(.secondary)
                }
                ForEach(days, id: \.key) { day, items in
                    Section(day.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                        ForEach(items) { row in
                            let label = MoneyRow(symbol: row.symbol, title: row.title, detail: row.detail, amount: row.amount, isIncome: row.isIncome)
                            if let target = row.composer { Button { composer = target } label: { label }.buttonStyle(.plain) } else { label }
                        }
                    }
                }
            }
            .jarList()
            .searchable(text: $search, prompt: "Search this month")
            .refreshable { await store.syncNow() }
            .navigationTitle("Transactions")
            .toolbar { ToolbarItem(placement: .primaryAction) { AddMenu(composer: $composer) } }
        }
        .sheet(item: $composer) { TransactionForm($0) }
    }
}

struct TransactionForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    private let expense: Expense?
    private let income: Income?
    private let isIncome: Bool
    @ViewState private var amount: String
    @ViewState private var date: Date
    @ViewState private var nameID: UUID?
    @ViewState private var newName = ""
    @ViewState private var accountID: UUID?
    @ViewState private var reference: String
    @ViewState private var note: String
    @ViewState private var confirmDelete = false

    init(_ composer: Composer) {
        var expense: Expense?, income: Income?, isIncome = false
        switch composer {
        case .new(let kind): isIncome = kind
        case .expense(let e): expense = e
        case .income(let i): income = i; isIncome = true
        }
        self.expense = expense
        self.income = income
        self.isIncome = isIncome
        _amount = ViewState(initialValue: (expense?.amount ?? income?.amount).map { Money.plain($0) } ?? "")
        _date = ViewState(initialValue: expense?.date ?? income?.date ?? Date())
        _nameID = ViewState(initialValue: expense?.categoryID ?? income?.sourceID)
        _accountID = ViewState(initialValue: expense?.accountID ?? income?.accountID)
        _reference = ViewState(initialValue: expense?.reference ?? income?.reference ?? "")
        _note = ViewState(initialValue: expense?.note ?? income?.note ?? "")
    }

    private var isNew: Bool { expense == nil && income == nil }
    private var word: String { isIncome ? "income" : "expense" }

    var body: some View {
        FormSheet(title: "\(isNew ? "Add" : "Edit") \(word)", confirm: isNew ? "Add" : "Save",
                  disabled: Money.parse(amount) == nil || !ReferenceField.isFine(reference), action: save) {
            Section { AmountField(text: $amount) }
            Section {
                NamePicker(title: isIncome ? "Source" : "Category", items: isIncome ? store.data.incomeSources : store.data.categories, selection: $nameID, newName: $newName)
                AccountPicker(title: isIncome ? "Received in" : "Paid from", selection: $accountID)
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
            }
            Section {
                TextField("Note", text: $note)
                ReferenceField(text: $reference)
            }
            if !isNew { Button("Delete \(word)", role: .destructive) { confirmDelete = true }.foregroundStyle(Theme.spent) }
        }
        .confirmationDialog("Delete this \(word)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete \(word)", role: .destructive) {
                let done = store.update { d in
                    d.expenses.removeAll { $0.id == expense?.id }
                    d.incomes.removeAll { $0.id == income?.id }
                }
                if done { dismiss() }
            }
        } message: { Text(expense?.emi == nil ? "This can't be undone." : "The EMI will go back to unpaid.") }
    }

    private func save() -> Bool {
        guard let paise = Money.parse(amount) else { return false }
        let ref = reference.isEmpty ? nil : reference
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.update { d in
            if isIncome {
                let source = AppData.addName(newName, to: &d.incomeSources) ?? nameID
                var n = Income(amount: paise, date: date, sourceID: source, accountID: accountID, reference: ref, note: text)
                if let income { n.id = income.id }
                if let i = d.incomes.firstIndex(where: { $0.id == n.id }) { d.incomes[i] = n } else { d.incomes.append(n) }
            } else {
                let category = AppData.addName(newName, to: &d.categories) ?? nameID
                var e = Expense(amount: paise, date: date, categoryID: category, accountID: accountID, reference: ref, note: text)
                if let expense { e.id = expense.id; e.emi = expense.emi }
                if let i = d.expenses.firstIndex(where: { $0.id == e.id }) { d.expenses[i] = e } else { d.expenses.append(e) }
            }
        }
    }
}
