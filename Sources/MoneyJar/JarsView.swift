import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct JarsView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var creating = false
    @ViewState private var paying: Jar?

    var body: some View {
        if let id = store.openJarID, let jar = store.data.jars.first(where: { $0.id == id }) {
            JarDetailView(jar: jar)
        } else {
            let saved = store.data.jars.reduce(0) { $0 + store.data.saved(in: $1.id) }
            let goal = store.data.jars.reduce(0) { $0 + $1.goal }
            Page(title: "Jars") {
                Button { creating = true } label: { Label("New jar", systemImage: "plus") }.buttonStyle(.primary)
            } content: {
                if store.data.jars.isEmpty {
                    EmptyPanel(symbol: "shippingbox", title: "What are you saving for?",
                               message: "Make a jar for each goal, like a trip or an emergency fund, and watch it fill up.",
                               button: "Make a jar") { creating = true }
                } else {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            AmountText(Money.format(saved)).font(.title2.weight(.semibold)).monospacedDigit()
                            AmountText("saved of \(Money.format(goal))").foregroundStyle(.secondary).monospacedDigit()
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 16)], spacing: 16) {
                            ForEach(store.data.jars) { jar in JarCard(jar: jar) { paying = jar } }
                        }
                    }
                }
            }
            .sheet(isPresented: $creating) { JarEditor(jar: nil) }
            .sheet(item: $paying) { PutMoneySheet(jar: $0) }
        }
    }
}

struct MonthlyStatus: View {
    @EnvironmentObject private var store: AppStore
    let jar: Jar

    var body: some View {
        if store.data.saved(in: jar.id) >= jar.goal {
            Label("Goal reached", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
        } else if let monthly = jar.monthly {
            let done = store.data.contributed(to: jar.id, inMonthOf: Date())
            if done >= monthly {
                Label("This month is done", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            } else {
                Label { AmountText(done == 0 ? "\(Money.format(monthly)) due this month" : "\(Money.format(monthly - done)) left this month") } icon: {
                    Image(systemName: "calendar")
                }.foregroundStyle(.secondary)
            }
        } else {
            Label("Add any time", systemImage: "calendar").foregroundStyle(.secondary)
        }
    }
}

struct JarCard: View {
    @EnvironmentObject private var store: AppStore
    let jar: Jar
    let pay: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        let saved = max(store.data.saved(in: jar.id), 0)
        let color = Theme.jar(jar.color)
        VStack(spacing: 0) {
            Button { store.openJarID = jar.id } label: {
                VStack(spacing: 0) {
                    JarPicture(level: Double(saved) / Double(max(jar.goal, 1)), color: color)
                        .frame(height: 150).scaleEffect(hovering ? 1.03 : 1).animation(.easeOut(duration: 0.18), value: hovering)
                        .frame(maxWidth: .infinity).padding(.vertical, 22)
                        .background(color.opacity(0.13))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(jar.name).font(.headline).lineLimit(1)
                            Spacer()
                            AmountText("\(Money.percent(saved * 100 / max(jar.goal, 1)))").fontWeight(.medium).foregroundStyle(.secondary).monospacedDigit()
                        }
                        AmountText(Money.format(saved)).font(.title2.weight(.bold)).monospacedDigit()
                        AmountText("of \(Money.format(jar.goal))").foregroundStyle(.secondary).monospacedDigit()
                        MonthlyStatus(jar: jar).font(.callout).lineLimit(1).padding(.top, 5)
                    }
                    .padding([.horizontal, .top], 16)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Open \(jar.name)")
            Button("Put money", action: pay).buttonStyle(AppButtonStyle(kind: .secondary, wide: true)).padding(16)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
    }
}

struct JarDetailView: View {
    @EnvironmentObject private var store: AppStore
    let jar: Jar
    @ViewState private var paying = false
    @ViewState private var withdrawing = false
    @ViewState private var editing = false
    @ViewState private var entryToDelete: JarEntry?

    var body: some View {
        let saved = store.data.saved(in: jar.id)
        let color = Theme.jar(jar.color)
        let entries = store.data.entries(for: jar.id)
        Page(title: jar.name, back: { store.openJarID = nil }) {
            Button("Edit jar") { editing = true }.buttonStyle(.secondary)
        } content: {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 36) {
                    JarPicture(level: Double(max(saved, 0)) / Double(max(jar.goal, 1)), color: color).frame(height: 210)
                    VStack(alignment: .leading, spacing: 8) {
                        AmountText(Money.format(saved)).font(.system(size: 42, weight: .bold)).monospacedDigit()
                        AmountText(saved >= jar.goal ? "saved of \(Money.format(jar.goal))" : "\(Money.format(jar.goal - saved)) to go of \(Money.format(jar.goal))")
                            .font(.title3).foregroundStyle(.secondary).monospacedDigit()
                        MonthlyStatus(jar: jar)
                        if let bank = store.data.account(jar.bankID) { Text("Kept in \(bank.title)").foregroundStyle(.secondary) }
                        if let date = store.data.projectedFinish(for: jar), let monthly = jar.monthly {
                            AmountText("At \(Money.format(monthly)) a month, full by \(date.formatted(.dateTime.month(.wide).year()))").foregroundStyle(.secondary)
                        }
                        HStack(spacing: 10) {
                            Button("Put money") { paying = true }.buttonStyle(.primary)
                            Button("Take out") { withdrawing = true }.buttonStyle(.secondary).disabled(saved <= 0)
                        }
                        .padding(.top, 10)
                    }
                    Spacer(minLength: 0)
                }
                .padding(28)
                .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                Text("History").font(.title3.weight(.semibold))
                if entries.isEmpty { Footnote("Money you put in will be listed here.") } else {
                    VStack(spacing: 0) {
                        ForEach(entries) { entry in
                            if entry.id != entries.first?.id { Divider().padding(.leading, 16) }
                            EntryRow(entry: entry, account: store.data.account(entry.accountID)?.title, edit: { store.composer = .jarEntry(entry) }) { entryToDelete = entry }
                        }
                    }
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
                }
            }
        }
        .sheet(isPresented: $paying) { PutMoneySheet(jar: jar) }
        .sheet(isPresented: $withdrawing) { TakeOutSheet(jar: jar, available: saved) }
        .sheet(isPresented: $editing) { JarEditor(jar: jar) }
        .confirmationDialog("Delete this entry?", isPresented: .init(get: { entryToDelete != nil }, set: { if !$0 { entryToDelete = nil } }),
                            presenting: entryToDelete) { entry in
            Button("Delete entry", role: .destructive) { store.update { $0.entries.removeAll { $0.id == entry.id } } }
        } message: { Text("\(Money.format($0.amount)) will be removed from this jar's history\($0.kind == .withdrawal ? "" : " and from Transactions").") }
    }
}

struct EntryRow: View {
    /// Redraws the amounts when the eye hides or shows them.
    @EnvironmentObject private var store: AppStore
    let entry: JarEntry
    let account: String?
    let edit: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: edit) { HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text([entry.date.formatted(date: .abbreviated, time: .omitted), account.map { entry.kind == .withdrawal ? "back to \($0)" : "from \($0)" },
                      entry.reference.map { "ref \($0)" }, entry.note.isEmpty ? nil : entry.note].compactMap { $0 }.joined(separator: ", "))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            AmountText((entry.kind == .withdrawal ? "−" : "+") + Money.format(entry.amount)).monospacedDigit().fontWeight(.semibold)
            }.contentShape(Rectangle()) }.buttonStyle(.plain).help("Edit")
            Button(action: delete) { Image(systemName: "trash").foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Delete entry").accessibilityLabel("Delete entry")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var title: String {
        switch entry.kind {
        case .monthly: "Monthly contribution"
        case .custom: "Custom amount"
        case .withdrawal: "Taken out"
        }
    }
}
