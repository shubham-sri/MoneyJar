import Charts
import MoneyJarCore
import MoneyJarUI
import SwiftUI

extension DueItem {
    var statusText: String {
        let days = daysLeft()
        switch status() {
        case .paid: return "Paid"
        case .overdue: return days == -1 ? "1 day late" : "\(-days) days late"
        case .dueSoon: return days == 0 ? "Due today" : days == 1 ? "Due tomorrow" : "Due in \(days) days"
        case .upcoming: return "Due \(due.formatted(.dateTime.day().month()))"
        }
    }

    var statusSymbol: String {
        switch status() {
        case .paid: "checkmark.circle.fill"
        case .overdue: "exclamationmark.circle.fill"
        case .dueSoon: "clock.fill"
        case .upcoming: "calendar"
        }
    }

    var statusColor: Color {
        switch status() {
        case .paid: Theme.accent
        case .overdue: Theme.spent
        case .dueSoon: Theme.interest
        case .upcoming: .secondary
        }
    }
}

struct DueStatusLabel: View {
    let item: any DueItem
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: item.statusSymbol).foregroundStyle(item.statusColor)
            Text(item.statusText)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// A bar split into principal and interest, with both amounts written out.
struct PrincipalInterest: View {
    let principal: Paise
    let interest: Paise

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    Rectangle().fill(Theme.principal)
                    if interest > 0 {
                        Rectangle().fill(Theme.interest).frame(width: max(2, g.size.width * Double(interest) / Double(max(principal + interest, 1)) - 2))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            HStack(spacing: 18) {
                LegendValue(name: "Principal", value: principal, color: Theme.principal)
                LegendValue(name: "Interest", value: interest, color: Theme.interest)
            }
            .font(.callout)
        }
    }
}

struct EMIsView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var creating = false
    @ViewState private var paying: EMI?

    var body: some View {
        if let loan = store.data.loans.first(where: { $0.id == store.openLoanID }) { LoanDetail(loan: loan) } else { list }
    }

    private var list: some View {
        Page(title: "EMIs") {
            Button { creating = true } label: { Label("New EMI", systemImage: "plus") }.buttonStyle(.primary)
        } content: {
            if store.data.loans.isEmpty {
                EmptyPanel(symbol: "calendar.badge.clock", title: "Keep track of your EMIs",
                           message: "See how much of each payment is principal and interest, and get a reminder 3 days before it's due.",
                           button: "Add an EMI") { creating = true }
            } else {
                VStack(spacing: 16) {
                    ReminderNotice(reminders: store.reminders)
                    summary
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 16)], spacing: 16) {
                        ForEach(store.data.loans) { loan in LoanCard(loan: loan) { paying = $0 } }
                    }
                }
            }
        }
        .sheet(isPresented: $creating) { LoanEditor(loan: nil) }
        .sheet(item: $paying) { PayEMISheet(emi: $0) }
    }

    private var summary: some View {
        let month = store.data.emis(dueInMonthOf: Date())
        let left = month.filter { !$0.isPaid }.reduce(0) { $0 + $1.instalment.amount }
        return Card {
            HStack(alignment: .top) {
                Figure(label: "Due this month", value: Money.format(month.reduce(0) { $0 + $1.instalment.amount }))
                Figure(label: "Left to pay this month", value: Money.format(left))
                Figure(label: "Principal still owed", value: Money.format(store.data.loans.reduce(0) { $0 + store.data.outstanding(for: $1) }))
            }
        }
    }
}

struct Figure: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).foregroundStyle(.secondary)
            AmountText(value).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct LoanCard: View {
    @EnvironmentObject private var store: AppStore
    let loan: Loan
    let pay: (EMI) -> Void

    var body: some View {
        let emis = store.data.emis(for: loan)
        let paid = emis.filter(\.isPaid).count
        let next = emis.first { !$0.isPaid }
        Card {
            Button { store.openLoan(loan.id) } label: {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loan.title).font(.headline).lineLimit(1)
                            Text([loan.name.isEmpty ? nil : loan.provider, "\(Loan.formatRate(loan.rate))% interest"].compactMap { $0 }.joined(separator: ", "))
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        AmountText(Money.format((next?.instalment ?? emis.last?.instalment)?.amount ?? loan.emi)).font(.title3.weight(.semibold)).monospacedDigit()
                    }
                    if let next { PrincipalInterest(principal: next.instalment.principal, interest: next.instalment.interest) }
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.line)
                                Capsule().fill(Theme.accent).frame(width: g.size.width * Double(paid) / Double(max(emis.count, 1)))
                            }
                        }
                        .frame(height: 6).accessibilityHidden(true)
                        HStack {
                            Text("\(paid) of \(emis.count) paid")
                            Spacer()
                            AmountText("\(Money.format(store.data.outstanding(for: loan))) principal left").monospacedDigit()
                        }
                        .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("See the full schedule")
            Divider()
            HStack {
                if let next {
                    DueStatusLabel(item: next)
                    Spacer()
                    Button("Mark as paid") { pay(next) }.buttonStyle(.secondary)
                } else {
                    Label("All paid", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent).frame(height: 34)
                    Spacer()
                }
            }
        }
    }
}

/// The Overview card: what's due in the chosen month, plus anything late from before.
struct EMIMonthCard: View {
    @EnvironmentObject private var store: AppStore
    let month: Date
    @ViewState private var paying: EMI?

    var body: some View {
        let calendar = Calendar.current
        let isCurrent = calendar.isDate(month, equalTo: Date(), toGranularity: .month)
        let due = store.data.emis(dueInMonthOf: month)
        // Late ones from earlier months, and early next-month ones already inside the reminder window.
        let extra = isCurrent ? store.data.emisNeedingAttention().filter { !calendar.isDate($0.instalment.due, equalTo: month, toGranularity: .month) } : []
        let list = (extra + due).sorted { $0.instalment.due < $1.instalment.due }
        let total = due.reduce(0) { $0 + $1.instalment.amount }
        let left = due.filter { !$0.isPaid }.reduce(0) { $0 + $1.instalment.amount }
        let name = month.formatted(.dateTime.month(.wide))
        Card(title: "EMIs", detail: due.isEmpty ? "Nothing due in \(name)."
             : left == 0 ? "\(Money.format(total)) due in \(name), all paid." : "\(Money.format(total)) due in \(name), \(Money.format(left)) left to pay.") {
            if !due.isEmpty {
                PrincipalInterest(principal: due.reduce(0) { $0 + $1.instalment.principal }, interest: due.reduce(0) { $0 + $1.instalment.interest })
            }
            if !list.isEmpty {
                VStack(spacing: 0) {
                    ForEach(list) { emi in
                        Divider()
                        row(emi)
                    }
                }
            }
            Button("See all EMIs") { store.openLoanID = nil; store.section = .emis }.buttonStyle(.textLink)
        }
        .sheet(item: $paying) { PayEMISheet(emi: $0) }
    }

    private func row(_ emi: EMI) -> some View {
        HStack(spacing: 12) {
            Button { store.openLoan(emi.loan.id) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(emi.loan.title).fontWeight(.medium).lineLimit(1)
                        AmountText("Principal \(Money.format(emi.instalment.principal)), interest \(Money.format(emi.instalment.interest))")
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                    Spacer()
                    DueStatusLabel(item: emi).font(.callout)
                    AmountText(Money.format(emi.instalment.amount)).fontWeight(.semibold).monospacedDigit().frame(width: 110, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("See the full schedule")
            Group {
                if !emi.isPaid { Button("Mark as paid") { paying = emi }.buttonStyle(.secondary) } else { Color.clear.frame(height: 34) }
            }
            .frame(width: 122, alignment: .trailing)
        }
        .padding(.vertical, 9)
    }
}

struct LoanDetail: View {
    @EnvironmentObject private var store: AppStore
    let loan: Loan
    @ViewState private var editing = false
    @ViewState private var paying: EMI?
    @ViewState private var hovered: Date?

    var body: some View {
        let emis = store.data.emis(for: loan)
        let next = emis.first { !$0.isPaid }
        let interest = emis.reduce(0) { $0 + $1.instalment.interest }
        Page(title: loan.title, back: { store.openLoanID = nil }) {
            Button("Edit") { editing = true }.buttonStyle(.secondary)
            if let next { Button("Mark EMI \(next.instalment.number) as paid") { paying = next }.buttonStyle(.primary) }
        } content: {
            VStack(spacing: 16) {
                ReminderNotice(reminders: store.reminders)
                Card {
                    HStack(alignment: .top) {
                        Figure(label: "Monthly EMI", value: Money.format(loan.emi))
                        Figure(label: "Principal left", value: Money.format(store.data.outstanding(for: loan)))
                        Figure(label: "Total interest", value: Money.format(interest))
                        Figure(label: "Paid", value: "\(emis.filter(\.isPaid).count) of \(emis.count)")
                    }
                    Divider()
                    AmountText(terms(emis)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                chart(emis)
                schedule(emis)
            }
        }
        .sheet(isPresented: $editing) { LoanEditor(loan: loan) }
        .sheet(item: $paying) { PayEMISheet(emi: $0) }
    }

    private func terms(_ emis: [EMI]) -> String {
        func day(_ d: Date?) -> String { d?.formatted(.dateTime.day().month().year()) ?? "" }
        let account = store.data.account(loan.accountID).map { ", paid from \($0.title)" } ?? ""
        return "\(Money.format(loan.principal)) from \(loan.provider) at \(Loan.formatRate(loan.rate))% a year, started \(day(loan.startDate))\(account). "
            + "First EMI \(day(emis.first?.instalment.due)), last EMI \(day(emis.last?.instalment.due))."
    }

    private struct Bar: Identifiable { let date: Date; let principal: Paise; let interest: Paise; var id: Date { date } }

    private func chart(_ emis: [EMI]) -> some View {
        let calendar = Calendar.current
        let unit: Calendar.Component = emis.count > 24 ? .year : .month
        let bars = Dictionary(grouping: emis) { calendar.dateInterval(of: unit, for: $0.instalment.due)?.start ?? $0.instalment.due }
            .map { Bar(date: $0.key, principal: $0.value.reduce(0) { $0 + $1.instalment.principal }, interest: $0.value.reduce(0) { $0 + $1.instalment.interest }) }
            .sorted { $0.date < $1.date }
        func isHovered(_ bar: Bar) -> Bool { hovered.map { calendar.isDate($0, equalTo: bar.date, toGranularity: unit) } ?? false }
        let shown = bars.first(where: isHovered) ?? bars.last { $0.date <= Date() } ?? bars.first
        return Card(title: "Principal and interest", detail: unit == .year ? "What you pay each year." : "What you pay each month.") {
            if let shown {
                HStack(spacing: 18) {
                    Text(unit == .year ? shown.date.formatted(.dateTime.year()) : shown.date.formatted(.dateTime.month(.wide).year()))
                        .fontWeight(.medium).frame(width: 120, alignment: .leading)
                    LegendValue(name: "Principal", value: shown.principal, color: Theme.principal)
                    LegendValue(name: "Interest", value: shown.interest, color: Theme.interest)
                }
                .font(.callout)
            }
            Chart(bars) { bar in
                BarMark(x: .value("Date", bar.date, unit: unit), yStart: .value("Start", 0), yEnd: .value("Principal", Double(bar.principal) / 100),
                        width: .ratio(0.6))
                    .foregroundStyle(Theme.principal).opacity(hovered == nil || isHovered(bar) ? 1 : 0.4)
                BarMark(x: .value("Date", bar.date, unit: unit), yStart: .value("Principal", Double(bar.principal) / 100),
                        yEnd: .value("Total", Double(bar.principal + bar.interest) / 100), width: .ratio(0.6))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .foregroundStyle(Theme.interest).opacity(hovered == nil || isHovered(bar) ? 1 : 0.4)
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 8)) {
                    AxisValueLabel(format: unit == .year ? .dateTime.year() : .dateTime.month(.abbreviated).year(.twoDigits))
                }
            }
            .chartYAxis { moneyAxis() }
            .chartXSelection(value: $hovered)
            .frame(height: 200)
            .accessibilityHidden(!store.revealed)
            .accessibilityLabel("Principal and interest over the life of the loan. The schedule below has every amount.")
        }
    }

    private func schedule(_ emis: [EMI]) -> some View {
        Card(title: "Schedule") {
            LazyVStack(spacing: 0) {
                columns("No.", "Due", "EMI", "Principal", "Interest", "Left after") { Text("Status") }
                    .font(.callout).foregroundStyle(.secondary).padding(.bottom, 8)
                ForEach(emis) { emi in
                    let i = emi.instalment
                    Divider()
                    columns("\(i.number)", i.due.formatted(.dateTime.day().month().year()), Money.format(i.amount), Money.format(i.principal),
                            Money.format(i.interest), Money.format(i.balance)) {
                        if let payment = emi.payment {
                            Button { store.composer = .expense(payment) } label: { DueStatusLabel(item: emi) }.buttonStyle(.plain).help("Open the transaction")
                        } else if emi.isPaid {
                            DueStatusLabel(item: emi).help("Paid before you added this loan")
                        } else if emi.status() == .upcoming {
                            Button("Mark as paid") { paying = emi }.buttonStyle(.textLink)
                        } else {
                            Button { paying = emi } label: { DueStatusLabel(item: emi) }.buttonStyle(.plain).help("Mark as paid")
                        }
                    }
                    .frame(height: 38)
                }
            }
        }
    }

    private func columns<S: View>(_ number: String, _ due: String, _ amounts: String..., @ViewBuilder status: () -> S) -> some View {
        HStack(spacing: 10) {
            Text(number).frame(width: 34, alignment: .leading)
            Text(due).frame(width: 100, alignment: .leading)
            ForEach(Array(amounts.enumerated()), id: \.offset) { AmountText($0.element).frame(maxWidth: .infinity, alignment: .trailing) }
            status().frame(width: 122, alignment: .leading).padding(.leading, 14)
        }
        .monospacedDigit().lineLimit(1)
    }
}
