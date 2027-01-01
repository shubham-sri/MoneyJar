import MoneyJarCore
import MoneyJarUI
import SwiftUI

extension DueItem {
    var dueText: String {
        let days = daysLeft()
        switch days {
        case 0: return "Due today"
        case 1: return "Due tomorrow"
        case 2...: return "Due \(due.formatted(.dateTime.day().month(.wide)))"
        default: return days == -1 ? "1 day late" : "\(-days) days late"
        }
    }
}

struct LoansScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var adding = false
    @ViewState private var addingRecurring = false
    @ViewState private var editing: RecurringDue?
    @ViewState private var paying: RecurringDue?

    var body: some View {
        NavigationStack {
            List {
                Section("Recurring") {
                    if store.data.recurring.isEmpty {
                        Text("Add your rent, cook, maid or subscriptions, and get a reminder before each one.").foregroundStyle(.secondary)
                        Button("Add a payment") { addingRecurring = true }
                    }
                    ForEach(store.data.recurring.map { store.data.nextDue(for: $0) }.sorted { $0.due < $1.due }) { item in
                        RecurringRow(item: item, pay: { paying = item }) { editing = item }.padding(.vertical, 4)
                    }
                }
                if !store.hiddenEMIs.all { Section("EMIs") {
                    if store.shown.loans.isEmpty { Text("Add a loan or a purchase you're paying off monthly.").foregroundStyle(.secondary) }
                    ForEach(store.shown.loans) { loan in
                        NavigationLink(value: loan.id) {
                            let next = store.data.nextEMI(for: loan)
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(loan.title).fontWeight(.medium).lineLimit(1)
                                    Text(next?.dueText ?? "Paid off").font(.subheadline).foregroundStyle(next?.status() == .overdue ? Theme.spent : .secondary)
                                }
                                Spacer()
                                if let next { AmountText(Money.format(next.instalment.amount)).monospacedDigit().fontWeight(.medium) }
                            }
                            .padding(.vertical, 4)
                        }
                }
                } }
            }
            .jarList()
            .refreshable { await store.syncNow() }
            .eye(store)
            .navigationTitle("Payments")
            .navigationDestination(for: UUID.self) { LoanScreen(id: $0) }
            .toolbar { ToolbarItem(placement: .primaryAction) { Menu {
                Button("New recurring payment") { addingRecurring = true }
                if !store.hiddenEMIs.all { Button("New EMI") { adding = true } }
            } label: { Image(systemName: "plus") }.accessibilityLabel("Add") } }
        }
        .sheet(isPresented: $adding) { LoanForm(loan: nil) }
        .sheet(isPresented: $addingRecurring) { RecurringForm(item: nil) }
        .sheet(item: $editing) { RecurringForm(item: $0) }
        .sheet(item: $paying) { PayRecurringForm(item: $0) }
    }
}

struct LoanScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @ViewState private var paying: EMI?
    @ViewState private var editing = false

    var body: some View {
        if let loan = store.shown.loans.first(where: { $0.id == id }) { content(loan) } else {
            Text("This EMI was deleted.").foregroundStyle(.secondary).onAppear { dismiss() }
        }
    }

    private func content(_ loan: Loan) -> some View {
        let emis = store.data.emis(for: loan)
        let next = emis.first { !$0.isPaid }
        return List {
            Section {
                LabeledContent("Still owed") { AmountText(Money.format(store.data.outstanding(for: loan))) }
                LabeledContent("Monthly EMI") { AmountText(Money.format(loan.emi)) }
                LabeledContent("Interest", value: "\(Loan.formatRate(loan.rate))% a year")
                LabeledContent("Paid", value: "\(emis.filter(\.isPaid).count) of \(emis.count)")
                if let next { Button("Mark \(next.instalment.due.formatted(.dateTime.month(.wide))) EMI as paid") { paying = next } }
            }
            Section("Schedule") {
                ForEach(emis) { emi in
                    HStack {
                        Image(systemName: emi.isPaid ? "checkmark.circle.fill" : "circle").foregroundStyle(emi.isPaid ? Theme.accent : .secondary)
                            .accessibilityLabel(emi.isPaid ? "Paid" : "Not paid")
                        Text(emi.instalment.due.formatted(date: .abbreviated, time: .omitted))
                        Spacer()
                        AmountText(Money.format(emi.payment?.amount ?? emi.instalment.amount)).monospacedDigit().foregroundStyle(emi.isPaid ? .secondary : .primary)
                    }
                }
            }
        }
        .jarList()
        .eye(store)
        .navigationTitle(loan.title).smallTitle()
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = true } } }
        .sheet(item: $paying) { PayForm(emi: $0) }
        .sheet(isPresented: $editing) { LoanForm(loan: loan) }
    }
}

struct PayForm: View {
    @EnvironmentObject private var store: PhoneStore
    let emi: EMI
    @ViewState private var amount: String
    @ViewState private var date = Date()
    @ViewState private var accountID: UUID?
    @ViewState private var reference = ""

    init(emi: EMI) {
        self.emi = emi
        _amount = ViewState(initialValue: Money.plain(emi.instalment.amount))
        _accountID = ViewState(initialValue: emi.loan.accountID)
    }

    var body: some View {
        FormSheet(title: "Mark EMI as paid", confirm: "Save", disabled: Money.parse(amount) == nil || !ReferenceField.isFine(reference), action: {
            guard let paise = Money.parse(amount) else { return false }
            return store.update { $0.payEMI(emi, amount: paise, date: date, accountID: accountID, reference: reference.isEmpty ? nil : reference) }
        }) {
            Section { AmountField(text: $amount) } footer: {
                Text("\(emi.loan.title), EMI \(emi.instalment.number), due \(emi.instalment.due.formatted(.dateTime.day().month(.wide).year()))")
            }
            Section {
                AccountPicker(title: "Paid from", selection: $accountID)
                DatePicker("Paid on", selection: $date, in: ...Date(), displayedComponents: .date)
                ReferenceField(text: $reference)
            } footer: { Text("This adds an expense to Transactions. MoneyJar doesn't send the money.") }
        }
    }
}

struct LoanForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let loan: Loan?
    @ViewState private var amount: String
    @ViewState private var provider: String
    @ViewState private var name: String
    @ViewState private var rate: String
    @ViewState private var tenure: String
    @ViewState private var startDate: Date
    @ViewState private var dueDay: Int
    @ViewState private var firstOffset: Int
    @ViewState private var customEMI: String
    @ViewState private var accountID: UUID?
    @ViewState private var paidBefore: Int?
    @ViewState private var confirmDelete = false

    init(loan: Loan?) {
        self.loan = loan
        _amount = ViewState(initialValue: loan.map { Money.plain($0.principal) } ?? "")
        _provider = ViewState(initialValue: loan?.provider ?? "")
        _name = ViewState(initialValue: loan?.name ?? "")
        _rate = ViewState(initialValue: loan.map { Loan.formatRate($0.rate) } ?? "")
        _tenure = ViewState(initialValue: loan.map { String($0.tenure) } ?? "")
        _startDate = ViewState(initialValue: loan?.startDate ?? Date())
        _dueDay = ViewState(initialValue: loan?.dueDay ?? 5)
        _firstOffset = ViewState(initialValue: loan?.firstOffset ?? 1)
        _customEMI = ViewState(initialValue: loan?.customEMI.map { Money.plain($0) } ?? "")
        _accountID = ViewState(initialValue: loan?.accountID)
        _paidBefore = ViewState(initialValue: loan?.paidBefore)
    }

    /// What the form describes so far, or nil while something is missing.
    private var draft: Loan? {
        let who = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let principal = Money.parse(amount), let rate = Loan.parseRate(rate), let months = Int(tenure), (1...Loan.maxTenure).contains(months),
              !who.isEmpty, customEMI.isEmpty || Money.parse(customEMI) != nil else { return nil }
        var result = Loan(name: name.trimmingCharacters(in: .whitespacesAndNewlines), provider: who, principal: principal, rate: rate, tenure: months,
                          startDate: startDate, dueDay: dueDay, firstOffset: firstOffset, customEMI: Money.parse(customEMI), accountID: accountID)
        if let loan { result.id = loan.id }
        let schedule = result.schedule(), today = Calendar.current.startOfDay(for: Date())
        result.paidBefore = min(paidBefore ?? schedule.filter { $0.due < today }.count, schedule.count)
        return result
    }

    var body: some View {
        let draft = draft, covers = draft?.emiCoversLoan ?? true
        FormSheet(title: loan == nil ? "New EMI" : "Edit EMI", confirm: loan == nil ? "Add" : "Save", disabled: draft == nil || !covers, action: save) {
            Section {
                field("Loan amount", $amount, "₹2,00,000", isMoney: true).amountKeyboard()
                field("Provider", $provider, "Bajaj Finance")
                field("What it's for", $name, "Optional")
            }
            Section {
                field("Interest, % a year", $rate, "0 for no-cost").amountKeyboard()
                field("Months", $tenure, "36").digitKeyboard()
                field("Lender's EMI", $customEMI, draft.map { Money.format($0.calculatedEMI) } ?? "Optional", isMoney: true).amountKeyboard()
            } footer: {
                if !covers { Text("That EMI is too low to pay off the loan in this time.").foregroundStyle(Theme.spent) }
                else if let draft { AmountText("\(Money.format(draft.emi)) a month") }
            }
            Section {
                DatePicker("Start date", selection: $startDate, displayedComponents: .date)
                Picker("Due every month on", selection: $dueDay) { ForEach(1...31, id: \.self) { Text("Day \($0)").tag($0) } }
                Picker("First EMI", selection: $firstOffset) {
                    ForEach(0...2, id: \.self) { offset in
                        Text(Loan(provider: "", principal: 1, rate: 0, tenure: 1, startDate: startDate, dueDay: dueDay, firstOffset: offset).dueDate(1).formatted(.dateTime.day().month().year())).tag(offset)
                    }
                }
                Stepper(value: .init(get: { draft?.paidBefore ?? 0 }, set: { paidBefore = $0 }), in: 0...max(draft?.schedule().count ?? 0, 0)) {
                    LabeledContent("Already paid", value: "\(draft?.paidBefore ?? 0)")
                }
                .disabled(draft == nil)
                AccountPicker(title: "Paid from", selection: $accountID)
            } footer: { Text("EMIs already paid aren't added to Transactions.") }
            if loan != nil { Button("Delete EMI", role: .destructive) { confirmDelete = true }.foregroundStyle(Theme.spent) }
        }
        .confirmationDialog("Delete “\(loan?.title ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete EMI", role: .destructive) { if let loan, store.update({ $0.deleteLoan(loan.id) }) { dismiss() } }
        } message: { Text("Its schedule is removed. Payments already in Transactions are kept.") }
    }

    private func field(_ label: String, _ text: Binding<String>, _ prompt: String, isMoney: Bool = false) -> some View {
        LabeledContent(label) {
            let box = TextField(label, text: text, prompt: Text(prompt)).labelsHidden().multilineTextAlignment(.trailing)
            if isMoney { box.modifier(AmountMask(store: store, text: text.wrappedValue)) } else { box }
        }
    }

    private func save() -> Bool {
        guard let draft, draft.emiCoversLoan else { return false }
        let saved = store.update { d in
            if let i = d.loans.firstIndex(where: { $0.id == draft.id }) { d.loans[i] = draft } else { d.loans.append(draft) }
        }
        if saved { store.askForReminders() }
        return saved
    }
}
