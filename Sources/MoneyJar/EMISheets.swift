import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct PayEMISheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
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

    private var ready: Bool { Money.parse(amount) != nil && (reference.isEmpty || Reference.isValid(reference)) }

    var body: some View {
        SheetFrame(title: "Mark EMI as paid",
                   buttons: SheetButtons(confirm: "Mark as paid", disabled: !ready, cancel: { dismiss() }, action: save)) {
            Text("\(emi.loan.title), EMI \(emi.instalment.number), due \(emi.instalment.due.formatted(.dateTime.day().month(.wide).year()))")
                .foregroundStyle(.secondary)
            BigAmountField(text: $amount, autofocus: false)
            PrincipalInterest(principal: emi.instalment.principal, interest: emi.instalment.interest)
            if let paid = Money.parse(amount), paid != emi.instalment.amount {
                Footnote("The EMI is \(Money.format(emi.instalment.amount)). Your transaction will show \(Money.format(paid)), and the schedule stays the same.").font(.callout)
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
        if store.update({ $0.payEMI(emi, amount: paise, date: date, accountID: accountID, reference: reference.isEmpty ? nil : reference) }) { dismiss() }
    }
}

struct LoanEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let loan: Loan?
    @ViewState private var amount: String
    @ViewState private var provider: String
    @ViewState private var name: String
    @ViewState private var rate: String
    @ViewState private var tenure: String
    @ViewState private var inYears = false
    @ViewState private var startDate: Date
    @ViewState private var dueDay: Int
    @ViewState private var firstOffset: Int
    @ViewState private var customEMI: String
    /// nil follows the dates until the user changes it.
    @ViewState private var paidBefore: Int?
    @ViewState private var accountID: UUID?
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
        _paidBefore = ViewState(initialValue: loan?.paidBefore)
        _accountID = ViewState(initialValue: loan?.accountID)
    }

    private var months: Int? {
        guard let n = Int(tenure), n > 0 else { return nil }
        let total = inYears ? n * 12 : n
        return total <= Loan.maxTenure ? total : nil
    }

    /// What the form describes so far, or nil while something is missing.
    private var draft: Loan? {
        let who = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let principal = Money.parse(amount), let rate = Loan.parseRate(rate), let months, !who.isEmpty,
              customEMI.isEmpty || Money.parse(customEMI) != nil else { return nil }
        var result = Loan(name: name.trimmingCharacters(in: .whitespacesAndNewlines), provider: who, principal: principal, rate: rate, tenure: months,
                          startDate: startDate, dueDay: dueDay, firstOffset: firstOffset, customEMI: Money.parse(customEMI), accountID: accountID)
        if let loan { result.id = loan.id }
        let schedule = result.schedule()
        let today = Calendar.current.startOfDay(for: Date())
        result.paidBefore = min(paidBefore ?? schedule.filter { $0.due < today }.count, schedule.count)
        return result
    }

    private func firstDue(_ offset: Int) -> Date {
        Loan(provider: "", principal: 1, rate: 0, tenure: 1, startDate: startDate, dueDay: dueDay, firstOffset: offset).dueDate(1)
    }

    var body: some View {
        let draft = draft
        let schedule = draft?.schedule() ?? []
        let covers = draft?.emiCoversLoan ?? true
        SheetFrame(title: loan == nil ? "New EMI" : "Edit EMI", width: 600,
                   buttons: SheetButtons(confirm: loan == nil ? "Add EMI" : "Save", disabled: draft == nil || !covers,
                                         delete: loan == nil ? nil : { confirmDelete = true }, cancel: { dismiss() }, action: save)) {
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Loan amount") { AmountBox(label: "Loan amount in rupees", text: $amount, prompt: "₹2,00,000") }
                Field(label: "Provider") { TextBox(label: "Provider", text: $provider, prompt: "Bajaj Finance") }
                Field(label: "What it's for (optional)") { TextBox(label: "What it's for", text: $name, prompt: "Bike") }
            }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Interest rate, % a year", hint: "Enter 0 for a no-cost EMI.") { TextBox(label: "Interest rate", text: $rate, prompt: "10.5") }
                Field(label: "Tenure") {
                    HStack(spacing: 8) {
                        TextBox(label: "Tenure", text: $tenure, prompt: inYears ? "3" : "36")
                            .onChange(of: tenure) { _, new in tenure = String(new.filter { $0.isASCII && $0.isNumber }.prefix(3)) }
                        Picker("Tenure unit", selection: $inYears) { Text("Months").tag(false); Text("Years").tag(true) }
                            .labelsHidden().pickerStyle(.segmented).fixedSize()
                    }
                }
            }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Start date") {
                    DatePicker("Start date", selection: $startDate, displayedComponents: .date).labelsHidden().controlSize(.large).frame(height: 36)
                }
                Field(label: "Due every month on") {
                    Picker("Due day", selection: $dueDay) { ForEach(1...31, id: \.self) { Text("Day \($0)").tag($0) } }
                        .labelsHidden().frame(height: 36)
                }
                Field(label: "First EMI") {
                    Picker("First EMI", selection: $firstOffset) {
                        ForEach(0...2, id: \.self) { Text(firstDue($0).formatted(.dateTime.day().month().year())).tag($0) }
                    }
                    .labelsHidden().frame(height: 36)
                }
            }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Monthly EMI (optional)", hint: covers ? "Only if your lender's figure is different." : "Too low to pay off the loan in this time.", isError: !covers) {
                    AmountBox(label: "Monthly EMI", text: $customEMI, prompt: draft.map { Money.format($0.calculatedEMI) } ?? "Calculated for you")
                }
                Field(label: "EMIs paid before today", hint: "These won't be added to Transactions.") {
                    Stepper(value: .init(get: { draft?.paidBefore ?? paidBefore ?? 0 }, set: { paidBefore = $0 }), in: 0...max(schedule.count, 0)) {
                        Text("\(draft?.paidBefore ?? paidBefore ?? 0)").monospacedDigit().frame(minWidth: 28, alignment: .leading)
                    }
                    .frame(height: 36).disabled(draft == nil)
                }
            }
            Field(label: "Paid from") { AccountChips(selection: $accountID) }
            preview(draft, schedule, covers)
        }
        .confirmationDialog("Delete “\(loan?.title ?? "")”?", isPresented: $confirmDelete) {
            Button("Delete EMI", role: .destructive) {
                if let loan, store.update({ $0.deleteLoan(loan.id) }) { store.openLoanID = nil; dismiss() }
            }
        } message: { Text("Its schedule and reminders are removed. Payments already in Transactions are kept.") }
    }

    private func preview(_ draft: Loan?, _ schedule: [Instalment], _ covers: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let draft, covers, let last = schedule.last {
                HStack(alignment: .firstTextBaseline) {
                    AmountText("\(Money.format(draft.emi)) a month").font(.title3.weight(.semibold)).monospacedDigit()
                    Spacer()
                    Text("\(schedule.count) EMIs, last on \(last.due.formatted(.dateTime.day().month().year()))").foregroundStyle(.secondary)
                }
                PrincipalInterest(principal: draft.principal, interest: schedule.reduce(0) { $0 + $1.interest })
            } else {
                Text("Fill in the amount, provider, rate and tenure to see the EMI.").foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: 11))
    }

    private func save() {
        guard let draft, draft.emiCoversLoan else { return }
        let saved = store.update { data in
            if let i = data.loans.firstIndex(where: { $0.id == draft.id }) { data.loans[i] = draft } else { data.loans.append(draft) }
        }
        guard saved else { return }
        let data = store.data, reminders = store.reminders
        Task { await reminders.ask(thenSchedule: data) }
        dismiss()
    }
}
