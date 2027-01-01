import MoneyJarCore
import MoneyJarUI
import SwiftUI

enum TransactionKind: String, CaseIterable, Identifiable {
    case expense = "Expense", income = "Income"
    var id: String { rawValue }
}

enum Composer: Identifiable {
    case new(TransactionKind), expense(Expense), income(Income), newTransfer, transfer(Transfer), jarEntry(JarEntry)
    var id: String {
        switch self {
        case .new(let kind): "new \(kind.rawValue)"
        case .expense(let e): e.id.uuidString
        case .income(let i): i.id.uuidString
        case .newTransfer: "new transfer"
        case .transfer(let t): t.id.uuidString
        case .jarEntry(let e): e.id.uuidString
        }
    }
}

struct TransactionFilter: Equatable {
    enum Category: Hashable { case any, none, some(UUID) }
    enum Kind { case expense, income, transfer }
    var kind: Kind?
    var category: Category = .any
    var account: UUID?
    var isActive: Bool { category != .any || account != nil }
}

struct TransactionsView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var search = ""

    private struct Row: Identifiable {
        enum Target { case edit(Composer), jar(JarEntry) }
        let id: UUID, date: Date, title: String, detail: String, symbol: String, amount: Paise, kind: TransactionFilter.Kind, target: Target
    }

    private var rows: [Row] {
        let d = store.data, f = store.filter
        func join(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: ", ") }
        let spent: [Row] = ![nil, .expense].contains(f.kind) ? [] : d.expenses(inMonthOf: store.month).compactMap { e in
            switch f.category {
            case .any: break
            case .none: if e.categoryID != nil { return nil }
            case .some(let id): if e.categoryID != id { return nil }
            }
            if let a = f.account, e.accountID != a { return nil }
            let name = d.categoryName(e.categoryID)
            return Row(id: e.id, date: e.date, title: e.note.isEmpty ? name : e.note,
                       detail: join([e.countsIn, e.note.isEmpty ? nil : name, d.account(e.accountID)?.title, e.reference.map { "ref \($0)" }]),
                       symbol: Theme.categoryIcon(name), amount: e.amount, kind: .expense, target: .edit(.expense(e)))
        }
        let received: [Row] = ![nil, .income].contains(f.kind) || f.category != .any ? [] : d.incomes(inMonthOf: store.month).compactMap { i in
            if let a = f.account, i.accountID != a { return nil }
            let name = d.sourceName(i.sourceID)
            return Row(id: i.id, date: i.date, title: i.note.isEmpty ? name : i.note,
                       detail: join([i.countsIn, i.note.isEmpty ? nil : name, d.account(i.accountID)?.title, i.reference.map { "ref \($0)" }]),
                       symbol: "arrow.down.left", amount: i.amount, kind: .income, target: .edit(.income(i)))
        }
        let moved: [Row] = ![nil, .transfer].contains(f.kind) || f.category != .any ? [] : d.selfTransfers(inMonthOf: store.month).compactMap { t in
            if let a = f.account, t.accountID != a, d.jars.first(where: { $0.id == t.jarID })?.bankID != a { return nil }
            return Row(id: t.id, date: t.date, title: "Self transfer",
                       detail: join([d.route(t), t.reference.map { "ref \($0)" },
                                     t.note.isEmpty ? nil : t.note]),
                       symbol: "arrow.left.arrow.right", amount: t.amount, kind: .transfer, target: .jar(t))
        }
        let between: [Row] = ![nil, .transfer].contains(f.kind) || f.category != .any ? [] : d.accountTransfers(inMonthOf: store.month).compactMap { t in
            if let a = f.account, t.fromID != a, t.toID != a { return nil }
            return Row(id: t.id, date: t.date, title: "Self transfer",
                       detail: join([d.route(t), t.reference.map { "ref \($0)" }, t.note.isEmpty ? nil : t.note]),
                       symbol: "arrow.left.arrow.right", amount: t.amount, kind: .transfer, target: .edit(.transfer(t)))
        }
        return (spent + received + moved + between).filter {
            search.isEmpty || ([$0.title, $0.detail] + (Money.hidden ? [] : [Money.exact($0.amount), Money.plain($0.amount)])).contains { $0.localizedCaseInsensitiveContains(search) }
        }
        .sorted { $0.date > $1.date }
    }

    var body: some View {
        let list = rows
        let days = Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
        Page(title: "Transactions") {
            MonthStepper(month: $store.month)
            Button("Transfer") { store.composer = .newTransfer }.buttonStyle(.secondary).help("Move money between your accounts")
            Button("Add income") { store.composer = .new(.income) }.buttonStyle(.secondary)
            Button { store.composer = .new(.expense) } label: { Label("Add expense", systemImage: "plus") }.buttonStyle(.primary)
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                filters
                if list.isEmpty {
                    if store.filter.isActive || store.filter.kind != nil || !search.isEmpty {
                        EmptyPanel(symbol: "line.3.horizontal.decrease", title: "Nothing matches", message: "Try another month, or clear the filters.",
                                   button: "Clear filters") { store.filter = .init(); search = "" }
                    } else {
                        EmptyPanel(symbol: "list.bullet.rectangle", title: "Nothing recorded in \(store.month.formatted(.dateTime.month(.wide)))",
                                   message: "Add groceries, bills or anything else you pay for.", button: "Add expense") { store.composer = .new(.expense) }
                    }
                } else {
                    let sum = { (kind: TransactionFilter.Kind) in list.reduce(0) { $1.kind == kind ? $0 + $1.amount : $0 } }
                    let out = sum(.expense), into = sum(.income)
                    let moved = list.reduce(0) { if case .jar = $1.target { $0 + $1.amount } else { $0 } }, between = sum(.transfer) - moved
                    AmountText([out > 0 ? "\(Money.format(out)) spent" : nil, into > 0 ? "\(Money.format(into)) received" : nil,
                          moved > 0 ? "\(Money.format(moved)) moved to jars" : nil,
                          between > 0 ? "\(Money.format(between)) moved between accounts" : nil]
                        .compactMap { $0 }.joined(separator: ", ")).foregroundStyle(.secondary)
                    ForEach(days, id: \.key) { day, items in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                            VStack(spacing: 0) {
                                ForEach(items) { row in
                                    if row.id != items.first?.id { Divider().padding(.leading, 62) }
                                    TransactionRow(symbol: row.symbol, title: row.title, detail: row.detail, amount: row.amount, isIncome: row.kind == .income,
                                                   help: "Edit") {
                                        switch row.target {
                                        case .edit(let composer): store.composer = composer
                                        case .jar(let entry): store.composer = .jarEntry(entry)
                                        }
                                    }
                                }
                            }
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
                        }
                    }
                }
            }
        }
    }

    private var filters: some View {
        HStack(spacing: 10) {
            Picker("Show", selection: $store.filter.kind) {
                Text("All").tag(TransactionFilter.Kind?.none)
                Text("Spent").tag(TransactionFilter.Kind?.some(.expense))
                Text("Received").tag(TransactionFilter.Kind?.some(.income))
                Text("Self transfers").tag(TransactionFilter.Kind?.some(.transfer))
            }
            .pickerStyle(.segmented).fixedSize()
            Picker("Category", selection: $store.filter.category) {
                Text("All categories").tag(TransactionFilter.Category.any)
                ForEach(store.data.categories) { Text($0.name).tag(TransactionFilter.Category.some($0.id)) }
                Text("Uncategorised").tag(TransactionFilter.Category.none)
            }
            .fixedSize()
            Picker("Account", selection: $store.filter.account) {
                Text("All accounts").tag(UUID?.none)
                ForEach(store.data.accounts) { Text($0.title).tag(UUID?.some($0.id)) }
            }
            .fixedSize()
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $search, prompt: Text("Search this month")).textFieldStyle(.plain)
            }
            .padding(.horizontal, 10).frame(minWidth: 130, maxWidth: 220).frame(height: 32)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
        }
        .labelsHidden()
    }
}

struct TransactionRow: View {
    /// Watched so the amount changes when it's hidden or shown.
    @EnvironmentObject private var store: AppStore
    let symbol: String
    let title: String
    let detail: String
    let amount: Paise
    let isIncome: Bool
    var help = "Edit"
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(isIncome ? Theme.accent : Color.primary)
                    .frame(width: 34, height: 34).background(Theme.well, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.medium).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                AmountText((isIncome ? "+" : "") + Money.format(amount)).fontWeight(.semibold).monospacedDigit()
                    .foregroundStyle(isIncome ? Theme.accent : Color.primary)
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(hovering ? Theme.well.opacity(0.7) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

struct TransactionEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    private let expense: Expense?
    private let income: Income?
    @ViewState private var kind: TransactionKind
    @ViewState private var amount: String
    @ViewState private var date: Date
    @ViewState private var shift: Int
    @ViewState private var categoryID: UUID?
    @ViewState private var sourceID: UUID?
    @ViewState private var accountID: UUID?
    @ViewState private var reference: String
    @ViewState private var note: String
    @ViewState private var confirmDelete = false

    init(_ composer: Composer) {
        var expense: Expense?, income: Income?, kind = TransactionKind.expense
        switch composer {
        case .new(let k): kind = k
        case .expense(let e): expense = e
        case .income(let i): income = i; kind = .income
        case .newTransfer, .transfer, .jarEntry: break
        }
        self.expense = expense
        self.income = income
        _kind = ViewState(initialValue: kind)
        _amount = ViewState(initialValue: (expense?.amount ?? income?.amount).map { Money.plain($0) } ?? "")
        _date = ViewState(initialValue: expense?.date ?? income?.date ?? Date())
        _shift = ViewState(initialValue: expense?.accountingShift ?? income?.accountingShift ?? 0)
        _categoryID = ViewState(initialValue: expense?.categoryID)
        _sourceID = ViewState(initialValue: income?.sourceID)
        _accountID = ViewState(initialValue: expense?.accountID ?? income?.accountID)
        _reference = ViewState(initialValue: expense?.reference ?? income?.reference ?? "")
        _note = ViewState(initialValue: expense?.note ?? income?.note ?? "")
    }

    private var isNew: Bool { expense == nil && income == nil }
    private var ready: Bool { Money.parse(amount) != nil && (reference.isEmpty || Reference.isValid(reference)) }

    var body: some View {
        SheetFrame(title: isNew ? (kind == .expense ? "Add expense" : "Add income") : (kind == .expense ? "Edit expense" : "Edit income"), width: 560,
                   buttons: SheetButtons(confirm: isNew ? "Add \(kind.rawValue.lowercased())" : "Save", disabled: !ready,
                                         delete: isNew ? nil : { confirmDelete = true }, cancel: { dismiss() }, action: save)) {
            BigAmountField(text: $amount)
            if kind == .expense {
                Field(label: "Category") {
                    NameChips(addTitle: "New category", items: store.data.categories, symbol: Theme.categoryIcon, selection: $categoryID) { name in
                        var id: UUID?
                        return store.update { id = AppData.addName(name, to: &$0.categories) } ? id : nil
                    }
                }
            } else {
                Field(label: "Received from") {
                    NameChips(addTitle: "New source", items: store.data.incomeSources, selection: $sourceID) { name in
                        var id: UUID?
                        return store.update { id = AppData.addName(name, to: &$0.incomeSources) } ? id : nil
                    }
                }
            }
            Field(label: kind == .expense ? "Paid from" : "Received in") { AccountChips(selection: $accountID) }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Date") {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().controlSize(.large).frame(height: 36)
                }
                Field(label: "Last 4 of UTR or transaction ID") { ReferenceBox(text: $reference) }
            }
            Field(label: "Counts in", hint: shift == 0 ? nil : "Monthly totals use this month. The transaction keeps its own date.") {
                Picker("Counts in", selection: $shift) {
                    ForEach([-1, 0, 1], id: \.self) { Text(Expense.accountingMonth(of: date, shift: $0).formatted(.dateTime.month(.wide).year())).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.large)
            }
            Field(label: "Note") { TextBox(label: "Note", text: $note, prompt: kind == .expense ? "Weekly vegetables" : "December salary") }
        }
        .confirmationDialog("Delete this \(kind.rawValue.lowercased())?", isPresented: $confirmDelete) {
            Button("Delete \(kind.rawValue.lowercased())", role: .destructive) {
                let done = store.update { d in
                    d.expenses.removeAll { $0.id == expense?.id }
                    d.incomes.removeAll { $0.id == income?.id }
                }
                if done { dismiss() }
            }
        } message: { Text(expense?.emi != nil ? "The EMI will go back to unpaid." : expense?.recurring != nil ? "The recurring payment will go back to unpaid." : "This can't be undone.") }
    }

    private func save() {
        guard ready, let paise = Money.parse(amount) else { return }
        let ref = reference.isEmpty ? nil : reference
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = store.update { d in
            if kind == .expense {
                var e = Expense(amount: paise, date: date, categoryID: categoryID, accountID: accountID, reference: ref, note: text)
                e.accountingShift = shift
                if let expense { e.id = expense.id; e.emi = expense.emi; e.recurring = expense.recurring }
                if let i = d.expenses.firstIndex(where: { $0.id == e.id }) { d.expenses[i] = e } else { d.expenses.append(e) }
            } else {
                var n = Income(amount: paise, date: date, sourceID: sourceID, accountID: accountID, reference: ref, note: text)
                n.accountingShift = shift
                if let income { n.id = income.id }
                if let i = d.incomes.firstIndex(where: { $0.id == n.id }) { d.incomes[i] = n } else { d.incomes.append(n) }
            }
        }
        if saved { dismiss() }
    }
}
