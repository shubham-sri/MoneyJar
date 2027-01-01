import Charts
import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct AnalyticsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("analyticsMonths") private var count = 6
    @ViewState private var hovered: String?

    private func label(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated)) }

    var body: some View {
        let totals = store.data.monthlyTotals(count: count, endingAt: Date())
        Page(title: "Analytics") {
            Picker("Period", selection: $count) {
                ForEach([3, 6, 12], id: \.self) { Text("\($0) months").tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        } content: {
            if totals.allSatisfy(\.isEmpty) {
                EmptyPanel(symbol: "chart.bar", title: "Nothing to analyse yet",
                           message: "Record some income and expenses, and this page will show where your money goes.",
                           button: "Add expense") { store.composer = .new(.expense) }
            } else {
                VStack(spacing: 16) {
                    cumulative(totals)
                    inAndOut(totals)
                    CategoryGridCard(count: count)
                    HStack(alignment: .top, spacing: 16) {
                        changes
                        byAccount
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func cumulative(_ totals: [MonthTotals]) -> some View {
        let sum = AppData.cumulative(totals)
        return Card(title: "Cumulative total", detail: "Everything over the last \(count) months, including this month so far.") {
            HStack {
                figure("Received", sum.received)
                figure("Spent", sum.spent)
                figure("Put in jars", sum.saved)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not spent").foregroundStyle(.secondary)
                    AmountText(sum.received > 0 ? Money.percent((sum.received - sum.spent) * 100 / sum.received) : "–").font(.title2.weight(.semibold))
                }
                .help("The share of what you received that you didn't spend")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func figure(_ name: String, _ amount: Paise) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).foregroundStyle(.secondary)
            AmountText(Money.format(amount)).font(.title2.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct Bar: Identifiable { let id: String; let month: String; let kind: String; let amount: Paise }

    private func inAndOut(_ totals: [MonthTotals]) -> some View {
        let bars = totals.flatMap { t in
            [("Received", t.received), ("Spent", t.spent), ("Put in jars", t.saved)].map {
                Bar(id: "\(t.month)\($0.0)", month: label(t.month), kind: $0.0, amount: $0.1)
            }
        }
        let shown = totals.first { label($0.month) == hovered } ?? totals.last!
        return Card(title: "Money in and out") {
            HStack(spacing: 18) {
                Text(shown.month.formatted(.dateTime.month(.wide).year())).fontWeight(.medium).frame(width: 120, alignment: .leading)
                LegendValue(name: "Received", value: shown.received, color: Theme.received)
                LegendValue(name: "Spent", value: shown.spent, color: Theme.spent)
                LegendValue(name: "Put in jars", value: shown.saved, color: Theme.saved)
            }
            .font(.callout)
            Chart(bars) { bar in
                BarMark(x: .value("Month", bar.month), y: .value("Amount", Double(bar.amount) / 100), width: .fixed(count == 12 ? 14 : 22))
                    .position(by: .value("Kind", bar.kind), axis: .horizontal, span: .ratio(count == 12 ? 0.8 : 0.6))
                    .foregroundStyle(by: .value("Kind", bar.kind))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .opacity(hovered == nil || hovered == bar.month ? 1 : 0.4)
            }
            .chartForegroundStyleScale(["Received": Theme.received, "Spent": Theme.spent, "Put in jars": Theme.saved])
            .chartLegend(.hidden)
            .chartXAxis { AxisMarks { AxisValueLabel() } }
            .chartYAxis { moneyAxis() }
            .chartXSelection(value: $hovered)
            .frame(height: 230)
            .accessibilityHidden(!store.revealed)
        }
    }

    private var changes: some View {
        let calendar = Calendar.current
        let today = Date(), day = calendar.component(.day, from: today)
        let previous = calendar.date(byAdding: .month, value: -1, to: today) ?? today
        let ids = Set((store.data.expenses(inMonthOf: today) + store.data.expenses(inMonthOf: previous)).map(\.categoryID))
        let movers = ids.map { id in
            (id: id, change: store.data.spent(inMonthOf: today, throughDay: day, category: .some(id))
                - store.data.spent(inMonthOf: previous, throughDay: day, category: .some(id)))
        }
        .filter { $0.change != 0 }.sorted { abs($0.change) > abs($1.change) }.prefix(5)
        return Card(title: "What changed this month", detail: "Compared with the same days in \(previous.formatted(.dateTime.month(.wide))).") {
            if movers.isEmpty { Footnote("No changes yet.") }
            ForEach(Array(movers), id: \.id) { mover in
                HStack(spacing: 10) {
                    Image(systemName: Theme.categoryIcon(store.data.categoryName(mover.id))).foregroundStyle(.secondary).frame(width: 18)
                    Text(store.data.categoryName(mover.id)).lineLimit(1)
                    Spacer()
                    Label { AmountText("\(Money.format(abs(mover.change))) \(mover.change > 0 ? "more" : "less")") } icon: {
                        Image(systemName: mover.change > 0 ? "arrow.up.right" : "arrow.down.right")
                    }
                        .monospacedDigit().foregroundStyle(mover.change > 0 ? Theme.spent : Theme.accent).fontWeight(.medium)
                }
            }
        }
    }

    private var byAccount: some View {
        Card(title: "Spending by account", detail: "Over the last \(count) months.") {
            BarList(items: Array(store.data.spendingByAccount(count: count, endingAt: Date()).prefix(6)), color: Theme.spent)
        }
    }
}

/// Every category against every month. Stronger cells are bigger amounts.
struct CategoryGridCard: View {
    @EnvironmentObject private var store: AppStore
    let count: Int

    var body: some View {
        let months = AppData.months(count: count, endingAt: Date())
        let rows = store.data.categoryGrid(count: count, endingAt: Date())
        let largest = Double(max(rows.flatMap(\.amounts).max() ?? 1, 1))
        Card(title: "Categories by month", detail: "Stronger colour means more. Click an amount to see its expenses.") {
            if rows.isEmpty { Footnote("No spending in this period.") } else {
                Grid(alignment: .trailing, horizontalSpacing: 3, verticalSpacing: 3) {
                    GridRow {
                        Text("Category").gridColumnAlignment(.leading)
                        ForEach(months, id: \.self) { Text($0.formatted(.dateTime.month(.abbreviated))).frame(maxWidth: .infinity) }
                        Text("Total").padding(.leading, 10)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    ForEach(rows) { row in
                        GridRow {
                            HStack(spacing: 8) {
                                Image(systemName: Theme.categoryIcon(row.name)).foregroundStyle(.secondary).frame(width: 18)
                                Text(row.name).lineLimit(1)
                            }
                            .frame(width: 130, alignment: .leading)
                            ForEach(Array(zip(months, row.amounts)), id: \.0) { month, amount in
                                Button { store.month = month; store.showExpenses(category: row.id) } label: {
                                    AmountText(amount == 0 ? "–" : Money.compact(amount)).monospacedDigit()
                                        .foregroundStyle(amount == 0 ? Color.secondary : Color.primary)
                                        .frame(maxWidth: .infinity, minHeight: 32)
                                        .background(amount == 0 ? Theme.well : Theme.spent.opacity(0.08 + 0.42 * Double(amount) / largest),
                                                    in: RoundedRectangle(cornerRadius: 5))
                                }
                                .buttonStyle(.plain).disabled(amount == 0)
                                .help("\(row.name), \(month.formatted(.dateTime.month(.wide))): \(Money.format(amount))")
                            }
                            AmountText(Money.format(row.total)).fontWeight(.medium).monospacedDigit().fixedSize().padding(.leading, 10)
                        }
                    }
                }
            }
        }
    }
}
