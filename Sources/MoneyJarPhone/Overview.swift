import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct OverviewScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var month = Date()
    @ViewState private var composer: Composer?
    @ViewState private var paying: EMI?
    @ViewState private var connecting = false

    var body: some View {
        let totals = store.data.totals(inMonthOf: month)
        let categories = store.data.spendingByCategory(inMonthOf: month)
        let due = store.data.emisNeedingAttention()
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if store.mac == nil { connectCard } else { SyncLine().padding(.horizontal, 4) }
                    Card {
                        MonthBar(month: $month)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(totals.left < 0 ? "Over by" : "Left this month").foregroundStyle(.secondary)
                            Text(Money.format(abs(totals.left))).font(.system(size: 36, weight: .bold)).monospacedDigit()
                                .foregroundStyle(totals.left < 0 ? Theme.spent : .primary).minimumScaleFactor(0.6).lineLimit(1)
                        }
                        VStack(spacing: 10) {
                            figure("Received", totals.received, Theme.received)
                            figure("Spent", totals.spent, Theme.spent)
                            figure("Put in jars", totals.saved, Theme.saved)
                        }
                    }
                    if !due.isEmpty {
                        Card(title: "EMIs to pay") {
                            ForEach(due) { emi in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(emi.loan.title).lineLimit(1)
                                        Text(emi.dueText).font(.footnote).foregroundStyle(emi.status() == .overdue ? Theme.spent : .secondary)
                                    }
                                    Spacer()
                                    Text(Money.format(emi.instalment.amount)).monospacedDigit()
                                    Button("Mark paid") { paying = emi }.buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                    if !categories.isEmpty {
                        Card(title: "Where it went") {
                            let largest = Double(max(categories[0].amount, 1))
                            ForEach(categories.prefix(6)) { item in
                                VStack(spacing: 6) {
                                    HStack {
                                        Image(systemName: Theme.categoryIcon(item.name)).foregroundStyle(.secondary).frame(width: 22)
                                        Text(item.name).lineLimit(1)
                                        Spacer()
                                        Text(Money.format(item.amount)).monospacedDigit().fontWeight(.medium)
                                    }
                                    GeometryReader { g in
                                        RoundedRectangle(cornerRadius: 3).fill(Theme.spent).frame(width: max(3, g.size.width * Double(item.amount) / largest))
                                    }
                                    .frame(height: 6)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.page.ignoresSafeArea())
            .refreshable { await store.syncNow() }
            .navigationTitle("Overview")
            .toolbar { ToolbarItem(placement: .primaryAction) { AddMenu(composer: $composer) } }
        }
        .sheet(item: $composer) { TransactionForm($0) }
        .sheet(item: $paying) { PayForm(emi: $0) }
        .sheet(isPresented: $connecting) { ConnectScreen() }
    }

    private var connectCard: some View {
        Card(title: "Use the data on your Mac") {
            Text("Connect to MoneyJar on your Mac to keep both the same.").foregroundStyle(.secondary)
            Button("Connect to your Mac") { connecting = true }.buttonStyle(.borderedProminent).tint(Theme.accentFill)
        }
    }

    private func figure(_ name: String, _ amount: Paise, _ color: Color) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
            Text(name)
            Spacer()
            Text(Money.format(amount)).monospacedDigit().fontWeight(.medium)
        }
        .accessibilityElement(children: .combine)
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
        } label: { Image(systemName: "plus") }
        .accessibilityLabel("Add")
    }
}
