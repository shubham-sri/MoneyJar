import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var connecting = false
    @ViewState private var confirmDisconnect = false
    @ViewState private var changingPIN = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let mac = store.mac {
                        LabeledContent("Connected to", value: mac.name)
                        SyncLine()
                        Button("Sync now") { Task { await store.syncNow() } }.disabled(store.syncStatus == .syncing)
                        Button("Disconnect", role: .destructive) { confirmDisconnect = true }.foregroundStyle(Theme.spent)
                    } else {
                        Button("Connect to your Mac") { connecting = true }
                    }
                } header: { Text("Sync") } footer: {
                    Text(store.mac == nil ? "On your Mac, open MoneyJar and choose iPhone in the sidebar to get a QR code."
                         : "Syncs while MoneyJar is open and unlocked on both, on the same Wi-Fi. If the same record was changed on both, the later change is kept.")
                    + Text(!store.hiddenEMIs.isEmpty ? " \(store.hiddenEMIs.all ? "EMIs" : "Some EMIs") are hidden on this iPhone, as chosen on your Mac. Totals still count their payments." : "")
                }
                Section {
                    NavigationLink("Accounts") { AccountsScreen() }
                    NavigationLink("Expense categories") { NamesScreen(isIncome: false) }
                    NavigationLink("Income sources") { NamesScreen(isIncome: true) }
                }
                ReminderSection(reminders: store.reminders)
                Section("Security") {
                    if VaultStore.touchIDAvailable {
                        Toggle("Unlock with \(VaultStore.biometryName)", isOn: .init(get: { store.touchIDEnabled }, set: { store.setTouchID($0) }))
                    }
                    Button("Change PIN") { changingPIN = true }
                    Button("Lock now") { store.lock() }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden).background(Theme.page.ignoresSafeArea())
            .navigationTitle("Settings")
        }
        .sheet(isPresented: $connecting) { ConnectScreen() }
        .sheet(isPresented: $changingPIN) { PINForm() }
        .confirmationDialog("Disconnect from \(store.mac?.name ?? "your Mac")?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { store.disconnect() }
        } message: { Text("Your data stays on both devices, but changes won't sync any more.") }
    }
}

struct PINForm: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var current = ""
    @ViewState private var pin = ""
    @ViewState private var again = ""
    @ViewState private var message: String?

    var body: some View {
        FormSheet(title: "Change PIN", confirm: "Change", disabled: current.isEmpty || !PINRule.isValid(pin) || PINRule.isWeak(pin) || pin != again, action: {
            message = store.changePIN(from: current, to: pin)
            return message == nil
        }) {
            Section {
                SecureField("Current PIN", text: $current).digitKeyboard()
                SecureField("New PIN, at least 6 digits", text: $pin).digitKeyboard()
                SecureField("New PIN again", text: $again).digitKeyboard()
            } footer: { if let problem = PINRule.problem(pin: pin, again: again) ?? message { Text(problem).foregroundStyle(Theme.spent) } }
        }
    }
}

struct AccountsScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var editing: Account?
    @ViewState private var adding = false

    var body: some View {
        List {
            if store.data.accounts.isEmpty { Text("Add the accounts you pay from.").foregroundStyle(.secondary) }
            ForEach(store.data.accounts) { account in
                Button { editing = account } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.title)
                            Text(account.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        let left = store.data.leftByAccount().first { $0.id == account.id }?.amount ?? 0
                        AmountText("\(Money.format(left)) left").monospacedDigit().foregroundStyle(left < 0 ? Theme.spent : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .jarList()
        .eye(store)
        .navigationTitle("Accounts").smallTitle()
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("New account") } }
        .sheet(isPresented: $adding) { AccountForm(account: nil) }
        .sheet(item: $editing) { AccountForm(account: $0) }
    }
}

struct AccountForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let account: Account?
    @ViewState private var title: String
    @ViewState private var bank: String
    @ViewState private var last4: String
    @ViewState private var opening: String
    @ViewState private var confirmDelete = false

    init(account: Account?) {
        self.account = account
        _title = ViewState(initialValue: account?.title ?? "")
        _bank = ViewState(initialValue: account?.bank ?? "")
        _last4 = ViewState(initialValue: account?.last4 ?? "")
        _opening = ViewState(initialValue: account?.opening.map { Money.plain($0) } ?? "")
    }

    /// What the account will show with the balance typed in the form.
    private var leftWithOpening: Paise? {
        guard let account, let amount = Money.parseOrZero(opening) else { return nil }
        return (store.data.leftByAccount().first { $0.id == account.id }?.amount ?? 0) - (store.data.account(account.id)?.opening ?? 0) + amount
    }

    private func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        FormSheet(title: account == nil ? "New account" : "Edit account", confirm: account == nil ? "Add" : "Save",
                  disabled: trim(title).isEmpty || trim(bank).isEmpty || !(last4.isEmpty || last4.count == 4) || Money.parseOrZero(opening) == nil, action: save) {
            Section {
                TextField("Title", text: $title, prompt: Text("Title, such as Salary account"))
                HStack {
                    TextField("Bank", text: $bank, prompt: Text("Bank"))
                    Menu("Choose") { ForEach(Account.commonBanks, id: \.self) { name in Button(name) { bank = name } } }.fixedSize()
                }
                TextField("Last 4 digits", text: $last4, prompt: Text("Last 4 digits (optional)")).digitKeyboard()
                    .onChange(of: last4) { _, new in last4 = String(new.filter { $0.isASCII && $0.isNumber }.suffix(4)) }
            }
            Section {
                LabeledContent("Opening balance") {
                    HStack(spacing: 2) {
                        Text("₹").foregroundStyle(.secondary)
                        TextField("Opening balance", text: $opening, prompt: Text("0")).labelsHidden().monospacedDigit().amountKeyboard().fixedSize()
                            .modifier(AmountMask(store: store, text: opening))
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Optional. What was in the account before the first thing you recorded here.")
                    if let left = leftWithOpening { AmountText("\(Money.format(left)) left now, including jars kept here. Compare this with your bank.") }
                }
            }
            if account != nil { Button("Delete account", role: .destructive) { confirmDelete = true }.foregroundStyle(Theme.spent) }
        }
        .confirmationDialog("Delete “\(account?.title ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) { if let account, store.update({ $0.deleteAccount(account.id) }) { dismiss() } }
        } message: { Text("Records that use it are kept without an account.\(account?.opening == nil ? "" : " Its opening balance is removed.")") }
    }

    private func save() -> Bool {
        var result = account ?? Account(title: "", bank: "")
        result.title = trim(title)
        result.bank = trim(bank)
        result.last4 = last4.isEmpty ? nil : last4
        result.opening = Money.parseOrZero(opening).flatMap { $0 > 0 ? $0 : nil }
        return store.update { d in
            if let i = d.accounts.firstIndex(where: { $0.id == result.id }) { d.accounts[i] = result } else { d.accounts.append(result) }
        }
    }
}

struct NamesScreen: View {
    @EnvironmentObject private var store: PhoneStore
    let isIncome: Bool
    @ViewState private var name = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField(isIncome ? "New source" : "New category", text: $name).onSubmit(add)
                    Button("Add", action: add).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                ForEach(isIncome ? store.data.incomeSources : store.data.categories) { Text($0.name) }
                    .onDelete { offsets in
                        store.update { d in
                            let ids = offsets.map { (isIncome ? d.incomeSources : d.categories)[$0].id }
                            for id in ids { if isIncome { d.deleteIncomeSource(id) } else { d.deleteCategory(id) } }
                        }
                    }
            } footer: { Text("Swipe to delete. Records that use it are kept.") }
        }
        .jarList()
        .navigationTitle(isIncome ? "Income sources" : "Expense categories").smallTitle()
    }

    private func add() {
        store.update { d in _ = isIncome ? AppData.addName(name, to: &d.incomeSources) : AppData.addName(name, to: &d.categories) }
        name = ""
    }
}
