import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct AccountsView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var creating = false
    @ViewState private var editing: Account?

    var body: some View {
        Page(title: "Accounts") {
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
            Divider()
            Text("This month").font(.callout.weight(.medium))
            HStack {
                figure("Received", received)
                figure("Spent", spent)
                figure("Into jars", jars)
            }
        }
        .contentShape(Rectangle())
    }

    private func figure(_ label: String, _ amount: Paise) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(Money.format(amount)).fontWeight(.medium).monospacedDigit()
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
    }

    private var bankName: String { (bank == Self.other ? otherBank : bank).trimmingCharacters(in: .whitespacesAndNewlines) }
    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { !name.isEmpty && !bankName.isEmpty && (last4.isEmpty || last4.count == 4) }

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
        }
        .confirmationDialog("Delete “\(account?.title ?? "")”?", isPresented: $confirmDelete) {
            Button("Delete account", role: .destructive) {
                if let account, store.update({ $0.deleteAccount(account.id) }) { dismiss() }
            }
        } message: {
            let count = account.map { store.data.recordCount(forAccount: $0.id) } ?? 0
            Text(count == 0 ? "No records use it." : "\(count) \(count == 1 ? "record uses" : "records use") it. They'll be kept without an account.")
        }
    }

    private func save() {
        guard ready else { return }
        var result = account ?? Account(title: "", bank: "")
        result.title = name
        result.bank = bankName
        result.last4 = last4.isEmpty ? nil : last4
        let saved = store.update { data in
            if let i = data.accounts.firstIndex(where: { $0.id == result.id }) { data.accounts[i] = result } else { data.accounts.append(result) }
        }
        if saved { onSave(result.id); dismiss() }
    }
}
