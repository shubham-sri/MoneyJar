import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct AccountsView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var creating = false
    @ViewState private var editing: Account?

    var body: some View {
        Page(title: "Accounts") {
            if store.data.accounts.count > 1 { Button("Transfer") { store.composer = .newTransfer }.buttonStyle(.secondary).help("Move money between your accounts") }
            Button { creating = true } label: { Label("New account", systemImage: "plus") }.buttonStyle(.primary)
        } content: {
            if store.data.accounts.isEmpty {
                EmptyPanel(symbol: "building.columns", title: "Add your bank accounts",
                           message: "Then choose one whenever you add an expense, record income or put money in a jar.",
                           button: "Add an account") { creating = true }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 16) {
                    ForEach(store.data.accounts) { account in
                        Button { editing = account } label: { AccountCard(account: account) }.buttonStyle(.plain).help("Edit \(account.title)")
                    }
                }
            }
        }
        .sheet(isPresented: $creating) { AccountEditor(account: nil) }
        .sheet(item: $editing) { AccountEditor(account: $0) }
    }
}

struct AccountCard: View {
    @EnvironmentObject private var store: AppStore
    let account: Account

    var body: some View {
        let received = store.data.incomes(inMonthOf: Date()).reduce(0) { $1.accountID == account.id ? $0 + $1.amount : $0 }
        let spent = store.data.expenses(inMonthOf: Date()).reduce(0) { $1.accountID == account.id ? $0 + $1.amount : $0 }
        let jars = store.data.entries.reduce(0) {
            $1.accountID == account.id && $1.kind != .withdrawal && Calendar.current.isDate($1.date, equalTo: Date(), toGranularity: .month) ? $0 + $1.amount : $0
        }
        let moved = store.data.accountTransfers(inMonthOf: Date()).reduce(0) { $0 + ($1.toID == account.id ? $1.amount : 0) - ($1.fromID == account.id ? $1.amount : 0) }
        Card {
            HStack(spacing: 12) {
                Text(account.bank.prefix(1).uppercased()).font(.title3.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(Theme.accentFill, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.title).font(.headline).lineLimit(1)
                    Text(account.bank).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let last4 = account.last4 { Text("•• \(last4)").monospacedDigit().foregroundStyle(.secondary).accessibilityLabel("ending \(last4)") }
            }
            let left = store.data.leftByAccount().first { $0.id == account.id }?.amount ?? 0
            VStack(alignment: .leading, spacing: 2) {
                Text("Left").font(.callout).foregroundStyle(.secondary)
                AmountText(Money.format(left)).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(left < 0 ? Theme.spent : .primary)
                let held = store.data.inJars(keptIn: account.id)
                AmountText(held > 0 ? "Includes \(Money.format(held)) in jars" : "No jars kept here").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .help("From everything you've recorded with this account")
            Divider()
            Text("This month").font(.callout.weight(.medium))
            HStack {
                figure("Received", received)
                figure("Spent", spent)
                figure("Into jars", jars)
            }
            if moved != 0 {
                AmountText("\(Money.format(abs(moved))) \(moved > 0 ? "more came in" : "more went out") through self transfers").font(.callout).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private func figure(_ label: String, _ amount: Paise) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            AmountText(Money.format(amount)).fontWeight(.medium).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AccountEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let account: Account?
    var onSave: (UUID) -> Void = { _ in }
    @ViewState private var title: String
    @ViewState private var bank: String
    @ViewState private var otherBank: String
    @ViewState private var last4: String
    @ViewState private var opening: String
    @ViewState private var confirmDelete = false

    private static let other = "Other bank"

    init(account: Account?, onSave: @escaping (UUID) -> Void = { _ in }) {
        self.account = account
        self.onSave = onSave
        let known = account.map { Account.commonBanks.contains($0.bank) } ?? true
        _title = ViewState(initialValue: account?.title ?? "")
        _bank = ViewState(initialValue: known ? account?.bank ?? Account.commonBanks[0] : Self.other)
        _otherBank = ViewState(initialValue: known ? "" : account?.bank ?? "")
        _last4 = ViewState(initialValue: account?.last4 ?? "")
        _opening = ViewState(initialValue: account?.opening.map { Money.plain($0) } ?? "")
    }

    private var bankName: String { (bank == Self.other ? otherBank : bank).trimmingCharacters(in: .whitespacesAndNewlines) }
    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { !name.isEmpty && !bankName.isEmpty && (last4.isEmpty || last4.count == 4) && Money.parseOrZero(opening) != nil }

    /// What the account will show with the balance typed in the form.
    private var leftWithOpening: Paise? {
        guard let account, let amount = Money.parseOrZero(opening) else { return nil }
        return (store.data.leftByAccount().first { $0.id == account.id }?.amount ?? 0) - (store.data.account(account.id)?.opening ?? 0) + amount
    }

    var body: some View {
        SheetFrame(title: account == nil ? "New account" : "Edit account", width: 440,
                   buttons: SheetButtons(confirm: account == nil ? "Add account" : "Save", disabled: !ready,
                                         delete: account == nil ? nil : { confirmDelete = true }, cancel: { dismiss() }, action: save)) {
            Field(label: "Title") { TextBox(label: "Title", text: $title, prompt: "Salary account") }
            Field(label: "Bank") {
                Picker("Bank", selection: $bank) {
                    ForEach(Account.commonBanks, id: \.self) { Text($0).tag($0) }
                    Divider()
                    Text("Other bank…").tag(Self.other)
                }
                .labelsHidden().frame(height: 36)
                if bank == Self.other { TextBox(label: "Bank name", text: $otherBank, prompt: "Bank name") }
            }
            Field(label: "Last 4 digits of the account number", hint: "Optional. MoneyJar never needs the full number.") {
                TextBox(label: "Last 4 digits", text: $last4, prompt: "4821")
                    .onChange(of: last4) { _, new in last4 = String(new.filter { $0.isASCII && $0.isNumber }.suffix(4)) }
            }
            Field(label: "Opening balance", hint: "Optional. What was in the account before the first thing you recorded here.") {
                AmountBox(label: "Opening balance", text: $opening, prompt: "0")
                if let left = leftWithOpening { Footnote("\(Money.format(left)) left now, including jars kept here. Compare this with your bank.").font(.callout) }
            }
        }
        .confirmationDialog("Delete “\(account?.title ?? "")”?", isPresented: $confirmDelete) {
            Button("Delete account", role: .destructive) {
                if let account, store.update({ $0.deleteAccount(account.id) }) { dismiss() }
            }
        } message: {
            let count = account.map { store.data.recordCount(forAccount: $0.id) } ?? 0
            Text(count == 0 ? "No records use it." : "\(count) \(count == 1 ? "record uses" : "records use") it. They'll be kept without an account.")
            if account?.opening != nil { Text("Its opening balance will be removed.") }
        }
    }

    private func save() {
        guard ready else { return }
        var result = account ?? Account(title: "", bank: "")
        result.title = name
        result.bank = bankName
        result.last4 = last4.isEmpty ? nil : last4
        result.opening = Money.parseOrZero(opening).flatMap { $0 > 0 ? $0 : nil }
        let saved = store.update { data in
            if let i = data.accounts.firstIndex(where: { $0.id == result.id }) { data.accounts[i] = result } else { data.accounts.append(result) }
        }
        if saved { onSave(result.id); dismiss() }
    }
}
