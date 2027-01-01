import Charts
import MoneyJarCore
import MoneyJarUI
import SwiftUI

/// The same cards, figures and order as the Mac's Overview, in one column.
struct OverviewScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var month = Date()
    @ViewState private var composer: Composer?
    @ViewState private var connecting = false
    @ViewState private var addingJar = false
    @ViewState private var allCategories = false

    private var isNew: Bool { store.data.expenses.isEmpty && store.data.incomes.isEmpty && store.data.entries.isEmpty && store.data.loans.isEmpty && store.data.recurring.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if store.mac == nil { connectCard } else { SyncLine().padding(.horizontal, 4) }
                    if isNew { gettingStarted } else {
                        MonthBar(month: $month)
                        MoneyFlowCard(month: store.data.totals(inMonthOf: month)) { composer = .new(isIncome: true) }
                        if !store.data.accounts.isEmpty { AccountsLeftCard() }
                        if !store.shown.loans.isEmpty { EMIMonthCard(month: month) }
                        if !store.data.recurring.isEmpty { RecurringMonthCard(month: month) }
                        PaceCard(month: month)
                        categories
                        jars
                        biggest
                    }
                }
                .padding(16)
            }
            .background(Theme.page.ignoresSafeArea())
            .refreshable { await store.syncNow() }
            .eye(store)
            .navigationTitle("Overview")
            .toolbar { ToolbarItem(placement: .primaryAction) { AddMenu(composer: $composer) } }
        }
        .sheet(item: $composer) { ComposerSheet(composer: $0) }
        .sheet(isPresented: $connecting) { ConnectScreen() }
        .sheet(isPresented: $addingJar) { JarForm(jar: nil) }
    }

    private var connectCard: some View {
        Card(title: "Use the data on your Mac") {
            Text("Connect to MoneyJar on your Mac to keep both the same.").foregroundStyle(.secondary)
            Button("Connect to your Mac") { connecting = true }.buttonStyle(.borderedProminent).tint(Theme.accentFill)
        }
    }

    private var gettingStarted: some View {
        Card(title: "Let's set up MoneyJar") {
            Text("Add your salary to see what's left each month, or make a jar for something you're saving towards.").foregroundStyle(.secondary)
            HStack {
                Button("Add income") { composer = .new(isIncome: true) }
                Button("New jar") { addingJar = true }
            }
            .buttonStyle(.bordered)
        }
    }

    private var categories: some View {
        let all = store.data.spendingByCategory(inMonthOf: month)
        let largest = Double(max(all.first?.amount ?? 1, 1))
        return Card(title: "Where it went") {
            if all.isEmpty { Text("No spending in \(month.formatted(.dateTime.month(.wide))).").foregroundStyle(.secondary) }
            ForEach(all.prefix(allCategories ? all.count : 5)) { item in
                NavigationLink { CategoryScreen(id: item.id, month: month) } label: {
                    VStack(spacing: 6) {
                        HStack {
                            Image(systemName: Theme.categoryIcon(item.name)).foregroundStyle(.secondary).frame(width: 22)
                            Text(item.name).lineLimit(1)
                            Spacer()
                            AmountText(Money.format(item.amount)).monospacedDigit().fontWeight(.medium)
                        }
                        GeometryReader { g in
                            UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4).fill(Theme.spent)
                                .frame(width: max(3, g.size.width * Double(item.amount) / largest))
                        }
                        .frame(height: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
            if all.count > 5 {
                Button(allCategories ? "Show fewer" : "See all \(all.count) categories") { allCategories.toggle() }.buttonStyle(.borderless)
            }
        }
    }

    private var jars: some View {
        Card(title: "Jars") {
            if store.data.jars.isEmpty {
                Text("Make a jar for something you're saving towards.").foregroundStyle(.secondary)
                Button("New jar") { addingJar = true }.buttonStyle(.bordered)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 18) {
                ForEach(store.data.jars.prefix(4)) { jar in
                    let saved = max(store.data.saved(in: jar.id), 0)
                    NavigationLink { JarScreen(id: jar.id) } label: {
                        VStack(spacing: 8) {
                            JarPicture(level: Double(saved) / Double(max(jar.goal, 1)), color: Theme.jar(jar.color)).frame(height: 104)
                            VStack(spacing: 1) {
                                Text(jar.name).fontWeight(.medium).lineLimit(1)
                                AmountText("\(Money.percent(saved * 100 / max(jar.goal, 1))) full").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var biggest: some View {
        let top = store.listed(store.data.expenses(inMonthOf: month)).sorted { $0.amount > $1.amount }.prefix(4)
        return Card(title: "Biggest expenses") {
            if top.isEmpty { Text(!store.hiddenEMIs.isEmpty ? "Nothing to show this month." : "Nothing recorded this month.").foregroundStyle(.secondary) }
            ForEach(top) { e in
                Button { composer = .expense(e) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.note.isEmpty ? store.data.categoryName(e.categoryID) : e.note).lineLimit(1)
                            Text(e.date.formatted(.dateTime.day().month())).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        AmountText(Money.format(e.amount)).fontWeight(.medium).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Everything received till now, and how it split between spending, jars and what's left. The chosen month is summed up below.
struct MoneyFlowCard: View {
    @EnvironmentObject private var store: PhoneStore
    let month: MonthTotals
    let addIncome: () -> Void

    var body: some View {
        let totals = store.data.totalsTillNow()
        let had = totals.opening + totals.received, hasIncome = had > 0
        let scale = Double(max(had, totals.spent + max(totals.inJars, 0), 1))
        Card {
            VStack(alignment: .leading, spacing: 2) {
                Text(!hasIncome ? "Spent till now" : totals.left >= 0 ? "Left over" : "Over by").foregroundStyle(.secondary)
                AmountText(Money.format(hasIncome ? abs(totals.left) : totals.spent)).font(.system(size: 36, weight: .bold)).monospacedDigit()
                    .minimumScaleFactor(0.6).lineLimit(1)
                if hasIncome {
                    AmountText(totals.left >= 0 ? "You've spent \(Money.percent(totals.spent * 100 / had)) of what you \(totals.opening > 0 ? "had" : "received")"
                         : "More went out than came in").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Button("Add what you received to see what's left", action: addIncome).buttonStyle(.borderless)
                }
            }
            GeometryReader { g in
                HStack(spacing: 2) {
                    segment(Theme.spent, totals.spent, scale, g.size.width)
                    segment(Theme.saved, totals.inJars, scale, g.size.width)
                    if totals.left > 0 { Rectangle().fill(Theme.left) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .frame(height: 18)
            .accessibilityHidden(true)
            VStack(spacing: 10) {
                if totals.opening > 0 { figure("Opening balance", totals.opening, .clear) }
                figure("Received till now", totals.received, .clear)
                figure("Spent till now", totals.spent, Theme.spent)
                figure("In jars now", totals.inJars, Theme.saved)
                figure("Left over", totals.left, Theme.left)
            }
            Divider()
            AmountText("In \(month.month.formatted(.dateTime.month(.wide))): received \(Money.format(month.received)), spent \(Money.format(month.spent)), \(month.saved < 0 ? "took \(Money.format(-month.saved)) from jars" : "put \(Money.format(month.saved)) in jars").")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func segment(_ color: Color, _ amount: Paise, _ scale: Double, _ width: CGFloat) -> some View {
        if amount > 0 { Rectangle().fill(color).frame(width: max(2, width * Double(amount) / scale - 2)) }
    }

    private func figure(_ name: String, _ amount: Paise, _ color: Color) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
            Text(name)
            Spacer()
            AmountText(Money.format(amount)).monospacedDigit().fontWeight(.medium)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What's in each account, with the jars kept there.
struct AccountsLeftCard: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        Card(title: "Left in each account", detail: "From everything you've recorded till now, including jars kept there. If one doesn't match your bank, set its opening balance in Settings, Accounts.") {
            ForEach(store.data.leftByAccount()) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).lineLimit(1)
                        let held = store.data.inJars(keptIn: item.id)
                        if held > 0 { AmountText("includes \(Money.format(held)) in jars").font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                    }
                    Spacer()
                    AmountText(Money.format(item.amount)).fontWeight(.medium).monospacedDigit().foregroundStyle(item.amount < 0 ? Theme.spent : .primary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct EMIMonthCard: View {
    @EnvironmentObject private var store: PhoneStore
    let month: Date
    @ViewState private var paying: EMI?

    var body: some View {
        let calendar = Calendar.current
        let isCurrent = calendar.isDate(month, equalTo: Date(), toGranularity: .month)
        let due = store.shown.emis(dueInMonthOf: month)
        // Late ones from earlier months, and early next-month ones already inside the reminder window.
        let extra = isCurrent ? store.shown.emisNeedingAttention().filter { !calendar.isDate($0.instalment.due, equalTo: month, toGranularity: .month) } : []
        let list = (extra + due).sorted { $0.instalment.due < $1.instalment.due }
        let total = due.reduce(0) { $0 + $1.instalment.amount }
        let left = due.filter { !$0.isPaid }.reduce(0) { $0 + $1.instalment.amount }
        let name = month.formatted(.dateTime.month(.wide))
        Card(title: "EMIs", detail: due.isEmpty ? "Nothing due in \(name)."
             : left == 0 ? "\(Money.format(total)) due in \(name), all paid." : "\(Money.format(total)) due in \(name), \(Money.format(left)) left to pay.") {
            if !due.isEmpty {
                split(due.reduce(0) { $0 + $1.instalment.principal }, due.reduce(0) { $0 + $1.instalment.interest })
            }
            ForEach(list) { emi in
                Divider()
                row(emi)
            }
        }
        .sheet(item: $paying) { PayForm(emi: $0) }
    }

    private func split(_ principal: Paise, _ interest: Paise) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    Rectangle().fill(Theme.principal)
                    if interest > 0 { Rectangle().fill(Theme.interest).frame(width: max(2, g.size.width * Double(interest) / Double(max(principal + interest, 1)))) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            LegendValue(name: "Principal", value: principal, color: Theme.principal)
            LegendValue(name: "Interest", value: interest, color: Theme.interest)
        }
        .font(.subheadline)
    }

    private func row(_ emi: EMI) -> some View {
        HStack {
            NavigationLink { LoanScreen(id: emi.loan.id) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(emi.loan.title).fontWeight(.medium).lineLimit(1)
                        Text(emi.isPaid ? "Paid" : emi.dueText).font(.footnote)
                            .foregroundStyle(emi.isPaid ? Theme.accent : emi.status() == .overdue ? Theme.spent : .secondary)
                    }
                    Spacer()
                    AmountText(Money.format(emi.instalment.amount)).fontWeight(.semibold).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !emi.isPaid { Button("Mark paid") { paying = emi }.buttonStyle(.bordered) }
        }
    }
}

/// Running total through the month, against the month before.
struct PaceCard: View {
    @EnvironmentObject private var store: PhoneStore
    let month: Date
    @ViewState private var touchedDay: Int?

    var body: some View {
        let calendar = Calendar.current
        let previous = calendar.date(byAdding: .month, value: -1, to: month) ?? month
        let isCurrent = calendar.isDate(month, equalTo: Date(), toGranularity: .month)
        let lastDay = isCurrent ? calendar.component(.day, from: Date()) : calendar.range(of: .day, in: .month, for: month)?.count ?? 31
        let now = store.data.dailyPace(inMonthOf: month, throughDay: lastDay)
        let before = store.data.dailyPace(inMonthOf: previous, throughDay: calendar.range(of: .day, in: .month, for: previous)?.count ?? 31)
        let day = min(max(touchedDay ?? lastDay, 1), 31)
        let nowName = month.formatted(.dateTime.month(.wide)), beforeName = previous.formatted(.dateTime.month(.wide))
        let nowTotal = now.last { $0.day <= day }?.total ?? 0, beforeTotal = before.last { $0.day <= day }?.total ?? 0

        Card(title: "Spending pace", detail: summary(now.last?.total ?? 0, before.last { $0.day <= lastDay }?.total ?? 0, beforeName, isCurrent)) {
            VStack(alignment: .leading, spacing: 6) {
                Text("By day \(day)").foregroundStyle(.secondary)
                LegendValue(name: nowName, value: day <= lastDay ? nowTotal : nil, color: Theme.spent)
                LegendValue(name: beforeName, value: beforeTotal, color: Color.secondary)
            }
            .font(.subheadline)
            Chart {
                ForEach(before) {
                    LineMark(x: .value("Day", $0.day), y: .value("Spent", Double($0.total) / 100), series: .value("Month", "before"))
                        .foregroundStyle(Color.secondary.opacity(0.6)).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                ForEach(now) {
                    AreaMark(x: .value("Day", $0.day), y: .value("Spent", Double($0.total) / 100)).foregroundStyle(Theme.spent.opacity(0.1))
                }
                ForEach(now) {
                    LineMark(x: .value("Day", $0.day), y: .value("Spent", Double($0.total) / 100), series: .value("Month", "now"))
                        .foregroundStyle(Theme.spent).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if touchedDay != nil { RuleMark(x: .value("Day", day)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1)) }
                if day <= lastDay {
                    PointMark(x: .value("Day", day), y: .value("Spent", Double(nowTotal) / 100)).symbolSize(150).foregroundStyle(Theme.card)
                    PointMark(x: .value("Day", day), y: .value("Spent", Double(nowTotal) / 100)).symbolSize(64).foregroundStyle(Theme.spent)
                }
            }
            .chartXScale(domain: 1...31)
            .chartXAxis { AxisMarks(values: [1, 8, 15, 22, 29]) { AxisValueLabel() } }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(Theme.line)
                    AxisValueLabel { if let rupees = value.as(Double.self) { AmountText(Money.compact(Paise(rupees * 100))) } }
                }
            }
            .chartXSelection(value: $touchedDay)
            .frame(height: 200)
            .accessibilityHidden(!store.revealed)
            .accessibilityLabel("Running total of spending in \(nowName) compared with \(beforeName)")
        }
    }

    private func summary(_ now: Paise, _ before: Paise, _ name: String, _ isCurrent: Bool) -> String {
        if before == 0 { return "Nothing to compare with yet from \(name)." }
        let gap = now - before
        let when = isCurrent ? "than by this day in \(name)" : "than in \(name)"
        return gap == 0 ? "The same as \(name)." : "\(Money.format(abs(gap))) \(gap > 0 ? "more" : "less") \(when)."
    }
}

struct LegendValue: View {
    @EnvironmentObject private var store: PhoneStore
    let name: String
    let value: Paise?
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            Text(name).foregroundStyle(.secondary)
            Spacer()
            AmountText(value.map(Money.format) ?? "–").fontWeight(.medium).monospacedDigit()
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// One category's expenses in a month.
struct CategoryScreen: View {
    @EnvironmentObject private var store: PhoneStore
    let id: UUID?
    let month: Date
    @ViewState private var composer: Composer?

    var body: some View {
        let list = store.listed(store.data.expenses(inMonthOf: month)).filter { $0.categoryID == id }.sorted { $0.date > $1.date }
        let name = store.data.categoryName(id)
        List {
            Section(month.formatted(.dateTime.month(.wide).year())) {
                if list.isEmpty { Text(!store.hiddenEMIs.isEmpty ? "Nothing to show." : "Nothing recorded.").foregroundStyle(.secondary) }
                ForEach(list) { e in
                    Button { composer = .expense(e) } label: {
                        MoneyRow(symbol: Theme.categoryIcon(name), title: e.note.isEmpty ? name : e.note,
                                 detail: e.date.formatted(date: .abbreviated, time: .omitted), amount: e.amount)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .jarList()
        .eye(store)
        .navigationTitle(name).smallTitle()
        .sheet(item: $composer) { ComposerSheet(composer: $0) }
    }
}

struct SyncLine: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch store.syncStatus {
            case .idle, .syncing: Image(systemName: "arrow.triangle.2.circlepath"); Text("Syncing with \(store.mac?.name ?? "your Mac")…")
            case .synced(let date): Image(systemName: "checkmark.circle").foregroundStyle(Theme.accent); Text("Synced at \(date.formatted(date: .omitted, time: .shortened))")
            case .failed(let why): Image(systemName: "wifi.exclamationmark").foregroundStyle(Theme.interest); Text(why).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .font(.footnote).foregroundStyle(.secondary)
    }
}

struct AddMenu: View {
    @Binding var composer: Composer?

    var body: some View {
        Menu {
            Button("Add expense") { composer = .new(isIncome: false) }
            Button("Add income") { composer = .new(isIncome: true) }
            Button("Self transfer") { composer = .newTransfer }
        } label: { Image(systemName: "plus") }
        .accessibilityLabel("Add")
    }
}
