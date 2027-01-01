import Charts
import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var store: AppStore

    private var isNew: Bool { store.data.expenses.isEmpty && store.data.incomes.isEmpty && store.data.entries.isEmpty && store.data.loans.isEmpty && store.data.recurring.isEmpty }

    var body: some View {
        Page(title: "Overview") {
            if !isNew { MonthStepper(month: $store.month) }
            Button("Add income") { store.composer = .new(.income) }.buttonStyle(.secondary)
            Button { store.composer = .new(.expense) } label: { Label("Add expense", systemImage: "plus") }.buttonStyle(.primary)
        } content: {
            if isNew { GettingStarted() } else {
                VStack(spacing: 16) {
                    MoneyFlowCard(month: store.data.totals(inMonthOf: store.month))
                    if !store.data.accounts.isEmpty { AccountsLeftCard() }
                    if !store.data.loans.isEmpty { EMIMonthCard(month: store.month) }
                    if !store.data.recurring.isEmpty { RecurringMonthCard(month: store.month) }
                    HStack(alignment: .top, spacing: 16) {
                        PaceCard()
                        categories.frame(width: 330)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 16) {
                        jars
                        biggest.frame(width: 330)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var categories: some View {
        let all = store.data.spendingByCategory(inMonthOf: store.month)
        let total = max(all.reduce(0) { $0 + $1.amount }, 1)
        return Card(title: "Where it went") {
            if all.isEmpty { Footnote("No spending in \(store.month.formatted(.dateTime.month(.wide))).") }
            BarList(items: Array(all.prefix(5)), color: Theme.spent, symbol: Theme.categoryIcon,
                    help: { "\(Money.percent($0.amount * 100 / total)) of this month's spending. Click to see each expense." }) { store.showExpenses(category: $0.id) }
            if all.count > 5 { Button("See all \(all.count) categories") { store.section = .analytics }.buttonStyle(.textLink) }
        }
    }

    private var jars: some View {
        Card(title: "Jars") {
            if store.data.jars.isEmpty {
                Footnote("Make a jar for something you're saving towards.")
                Button("New jar") { store.section = .jars }.buttonStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                ForEach(store.data.jars.prefix(4)) { jar in
                    let saved = max(store.data.saved(in: jar.id), 0)
                    Button { store.openJar(jar.id) } label: {
                        VStack(spacing: 8) {
                            JarPicture(level: Double(saved) / Double(max(jar.goal, 1)), color: Theme.jar(jar.color)).frame(height: 104)
                            VStack(spacing: 1) {
                                Text(jar.name).fontWeight(.medium).lineLimit(1)
                                AmountText("\(Money.percent(saved * 100 / max(jar.goal, 1))) full").font(.callout).foregroundStyle(.secondary)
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
        let top = store.data.expenses(inMonthOf: store.month).sorted { $0.amount > $1.amount }.prefix(4)
        return Card(title: "Biggest expenses") {
            if top.isEmpty { Footnote("Nothing recorded this month.") }
            ForEach(top) { e in
                Button { store.composer = .expense(e) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.note.isEmpty ? store.data.categoryName(e.categoryID) : e.note).lineLimit(1)
                            Text(e.date.formatted(.dateTime.day().month())).font(.callout).foregroundStyle(.secondary)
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
    @EnvironmentObject private var store: AppStore
    let month: MonthTotals

    var body: some View {
        let totals = store.data.totalsTillNow()
        let had = totals.opening + totals.received, hasIncome = had > 0
        let scale = Double(max(had, totals.spent + max(totals.inJars, 0), 1))
        Card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(!hasIncome ? "Spent till now" : totals.left >= 0 ? "Left over" : "Over by").foregroundStyle(.secondary)
                    AmountText(Money.format(hasIncome ? abs(totals.left) : totals.spent)).font(.system(size: 42, weight: .bold)).monospacedDigit()
                }
                Spacer()
                if hasIncome {
                    AmountText(totals.left >= 0 ? "You've spent \(Money.percent(totals.spent * 100 / had)) of what you \(totals.opening > 0 ? "had" : "received")"
                         : "More went out than came in").foregroundStyle(.secondary)
                } else {
                    Button("Add what you received to see what's left") { store.composer = .new(.income) }.buttonStyle(.textLink)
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
            HStack(alignment: .top) {
                if totals.opening > 0 { figure("Opening balance", totals.opening, nil) }
                figure("Received till now", totals.received, nil)
                figure("Spent till now", totals.spent, Theme.spent)
                figure("In jars now", totals.inJars, Theme.saved)
                figure("Left over", totals.left, Theme.left)
            }
            Divider()
            AmountText("In \(month.month.formatted(.dateTime.month(.wide))): received \(Money.format(month.received)), spent \(Money.format(month.spent)), \(month.saved < 0 ? "took \(Money.format(-month.saved)) from jars" : "put \(Money.format(month.saved)) in jars").")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func segment(_ color: Color, _ amount: Paise, _ scale: Double, _ width: CGFloat) -> some View {
        if amount > 0 { Rectangle().fill(color).frame(width: max(2, width * Double(amount) / scale - 2)) }
    }

    private func figure(_ label: String, _ amount: Paise, _ color: Color?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let color { RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10) }
                Text(label).foregroundStyle(.secondary)
            }
            AmountText(Money.format(amount)).font(.title3.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What's in each account, with the jars kept there.
struct AccountsLeftCard: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Card(title: "Left in each account", detail: "From everything you've recorded till now, including jars kept there. If one doesn't match your bank, set its opening balance in Accounts.") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 14) {
                ForEach(store.data.leftByAccount()) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).foregroundStyle(.secondary).lineLimit(1)
                        AmountText(Money.format(item.amount)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(item.amount < 0 ? Theme.spent : .primary)
                        let held = store.data.inJars(keptIn: item.id)
                        if held > 0 { AmountText("includes \(Money.format(held)) in jars").font(.callout).foregroundStyle(.secondary).monospacedDigit() }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Button("See all accounts") { store.section = .accounts }.buttonStyle(.textLink)
        }
    }
}

/// Running total through the month, against the month before.
struct PaceCard: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var hoverDay: Int?

    var body: some View {
        let calendar = Calendar.current
        let month = store.month
        let previous = calendar.date(byAdding: .month, value: -1, to: month) ?? month
        let isCurrent = calendar.isDate(month, equalTo: Date(), toGranularity: .month)
        let lastDay = isCurrent ? calendar.component(.day, from: Date()) : calendar.range(of: .day, in: .month, for: month)?.count ?? 31
        let now = store.data.dailyPace(inMonthOf: month, throughDay: lastDay)
        let before = store.data.dailyPace(inMonthOf: previous, throughDay: calendar.range(of: .day, in: .month, for: previous)?.count ?? 31)
        let day = min(max(hoverDay ?? lastDay, 1), 31)
        let nowName = month.formatted(.dateTime.month(.wide)), beforeName = previous.formatted(.dateTime.month(.wide))
        let nowTotal = now.last { $0.day <= day }?.total ?? 0, beforeTotal = before.last { $0.day <= day }?.total ?? 0

        Card(title: "Spending pace", detail: summary(now.last?.total ?? 0, before.last { $0.day <= lastDay }?.total ?? 0, beforeName, isCurrent)) {
            HStack(spacing: 18) {
                Text("By day \(day)").foregroundStyle(.secondary)
                LegendValue(name: nowName, value: day <= lastDay ? nowTotal : nil, color: Theme.spent)
                LegendValue(name: beforeName, value: beforeTotal, color: Color.secondary)
            }
            .font(.callout)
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
                if hoverDay != nil { RuleMark(x: .value("Day", day)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1)) }
                if day <= lastDay {
                    PointMark(x: .value("Day", day), y: .value("Spent", Double(nowTotal) / 100)).symbolSize(150).foregroundStyle(Theme.card)
                    PointMark(x: .value("Day", day), y: .value("Spent", Double(nowTotal) / 100)).symbolSize(64).foregroundStyle(Theme.spent)
                }
            }
            .chartXScale(domain: 1...31)
            .chartXAxis { AxisMarks(values: [1, 8, 15, 22, 29]) { AxisValueLabel() } }
            .chartYAxis { moneyAxis() }
            .chartXSelection(value: $hoverDay)
            .frame(minHeight: 200)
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
    @EnvironmentObject private var store: AppStore
    let name: String
    let value: Paise?
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            Text(name).foregroundStyle(.secondary)
            AmountText(value.map(Money.format) ?? "–").fontWeight(.medium).monospacedDigit()
        }
        .lineLimit(1)
    }
}

@AxisContentBuilder
func moneyAxis() -> some AxisContent {
    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
        AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(Theme.line)
        AxisValueLabel { if let rupees = value.as(Double.self) { AmountText(Money.compact(Paise(rupees * 100))) } }
    }
}

struct GettingStarted: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var addingAccount = false

    var body: some View {
        HStack(spacing: 40) {
            JarPicture(level: 0.25, color: Theme.marigold).frame(height: 240)
            VStack(alignment: .leading, spacing: 18) {
                Text("Let's set up MoneyJar").font(.title.weight(.bold))
                step(done: !store.data.accounts.isEmpty, "Add your bank accounts", "So you know which one each payment came from.", "Add account") { addingAccount = true }
                step(done: !store.data.jars.isEmpty, "Make your first jar", "Give it a goal, like a trip or an emergency fund.", "New jar") { store.section = .jars }
                step(done: false, "Record what you received", "Add your salary to see what's left each month.", "Add income") { store.composer = .new(.income) }
            }
        }
        .padding(36)
        .frame(maxWidth: .infinity, minHeight: 440)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
        .sheet(isPresented: $addingAccount) { AccountEditor(account: nil) }
    }

    private func step(done: Bool, _ title: String, _ detail: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(done ? Theme.accent : Color.secondary)
                .accessibilityLabel(done ? "Done" : "To do")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
            }
            Spacer()
            Button(button, action: action).buttonStyle(.secondary)
        }
        .frame(maxWidth: 520)
    }
}
