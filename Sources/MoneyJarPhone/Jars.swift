import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct JarsScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var adding = false

    var body: some View {
        NavigationStack {
            List {
                if store.data.jars.isEmpty { Text("Make a jar for something you're saving for.").foregroundStyle(.secondary) }
                ForEach(store.data.jars) { jar in
                    NavigationLink(value: jar.id) {
                        let saved = max(store.data.saved(in: jar.id), 0)
                        HStack(spacing: 14) {
                            JarPicture(level: Double(saved) / Double(max(jar.goal, 1)), color: Theme.jar(jar.color)).frame(height: 56)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(jar.name).fontWeight(.medium).lineLimit(1)
                                AmountText("\(Money.format(saved)) of \(Money.format(jar.goal))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .jarList()
            .refreshable { await store.syncNow() }
            .eye(store)
            .navigationTitle("Jars")
            .navigationDestination(for: UUID.self) { JarScreen(id: $0) }
            .toolbar { ToolbarItem(placement: .primaryAction) { Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("New jar") } }
        }
        .sheet(isPresented: $adding) { JarForm(jar: nil) }
    }
}

struct JarScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @ViewState private var sheet: Sheet?
    @ViewState private var toDelete: JarEntry?
    @ViewState private var editingEntry: JarEntry?

    private enum Sheet: String, Identifiable { case put, take, edit; var id: String { rawValue } }

    var body: some View {
        // It may have been deleted on the Mac while open here.
        if let jar = store.data.jars.first(where: { $0.id == id }) { content(jar) } else {
            Text("This jar was deleted.").foregroundStyle(.secondary).onAppear { dismiss() }
        }
    }

    private func content(_ jar: Jar) -> some View {
        let saved = max(store.data.saved(in: jar.id), 0)
        return List {
            Section {
                VStack(spacing: 14) {
                    JarPicture(level: Double(saved) / Double(max(jar.goal, 1)), color: Theme.jar(jar.color)).frame(height: 150)
                    VStack(spacing: 2) {
                        AmountText(Money.format(saved)).font(.title.weight(.bold)).monospacedDigit()
                        AmountText("of \(Money.format(jar.goal))").foregroundStyle(.secondary).monospacedDigit()
                        if let bank = store.data.account(jar.bankID) { Text("Kept in \(bank.title)").font(.subheadline).foregroundStyle(.secondary) }
                        if let finish = store.data.projectedFinish(for: jar) {
                            Text("Full by \(finish.formatted(.dateTime.month(.wide).year()))").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 10) {
                        Button { sheet = .put } label: { Text("Put money").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(Theme.accentFill)
                        Button { sheet = .take } label: { Text("Take out").frame(maxWidth: .infinity) }.buttonStyle(.bordered).disabled(saved == 0)
                    }
                    .controlSize(.large)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            Section("History") {
                let entries = store.data.entries(for: jar.id)
                if entries.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
                ForEach(entries) { entry in
                    Button { editingEntry = entry } label: { MoneyRow(symbol: entry.kind == .withdrawal ? "arrow.up.right" : "arrow.down.left",
                             title: entry.note.isEmpty ? (entry.kind == .withdrawal ? "Taken out" : entry.kind == .monthly ? "Monthly amount" : "Put in") : entry.note,
                             detail: [entry.date.formatted(date: .abbreviated, time: .omitted), store.data.account(entry.accountID).map { "\(entry.kind == .withdrawal ? "back to" : "from") \($0.title)" }, entry.reference.map { "ref \($0)" }].compactMap { $0 }.joined(separator: ", "),
                             amount: entry.amount, isIncome: entry.kind != .withdrawal) }
                        .buttonStyle(.plain)
                        .swipeActions { Button("Delete") { toDelete = entry }.tint(.red) }
                }
            }
        }
        .jarList()
        .eye(store)
        .navigationTitle(jar.name).smallTitle()
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Edit") { sheet = .edit } } }
        .sheet(item: $sheet) { which in
            switch which {
            case .put: PutForm(jar: jar)
            case .take: TakeForm(jar: jar, available: saved)
            case .edit: JarForm(jar: jar)
            }
        }
        .sheet(item: $editingEntry) { JarEntryForm(entry: $0) }
        .confirmationDialog("Delete this entry?", isPresented: .init(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible, presenting: toDelete) { entry in
            Button("Delete entry", role: .destructive) { store.update { $0.entries.removeAll { $0.id == entry.id } } }
        }
    }
}

struct PutForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.openURL) private var openURL
    let jar: Jar
    @ViewState private var useMonthly: Bool
    @ViewState private var custom = ""
    @ViewState private var accountID: UUID?
    @ViewState private var date = Date()
    @ViewState private var reference = ""
    @ViewState private var note = ""
    @ViewState private var noUPIApp = false

    init(jar: Jar) {
        self.jar = jar
        _useMonthly = ViewState(initialValue: jar.monthly != nil)
        _accountID = ViewState(initialValue: jar.accountID)
    }

    private var amount: Paise? { useMonthly ? jar.monthly : Money.parse(custom) }

    var body: some View {
        FormSheet(title: "Put money in \(jar.name)", confirm: "Record", disabled: amount == nil || !ReferenceField.isFine(reference), action: record) {
            Section {
                if let monthly = jar.monthly {
                    Picker("Amount", selection: $useMonthly) {
                        Text("Monthly, \(Money.format(monthly))").tag(true)
                        Text("Another amount").tag(false)
                    }
                }
                if !useMonthly { AmountField(text: $custom) }
            }
            if let upi = jar.upiID {
                Section {
                    Button("Pay with a UPI app") { pay(upi) }.disabled(amount == nil)
                } footer: {
                    Text(noUPIApp ? "No UPI app opened. Pay \(upi) from your UPI app, then come back." : "Opens your UPI app with \(upi) filled in. Come back and enter the reference it gives you.")
                }
            }
            Section {
                AccountPicker(title: "From", selection: $accountID)
                if let bank = store.data.account(jar.bankID) { LabeledContent("To", value: bank.title) }
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                TextField("Note", text: $note)
                ReferenceField(text: $reference)
            }
        }
    }

    private func pay(_ upi: String) {
        guard let amount, let url = URL(string: UPI.link(id: upi, payee: jar.payeeName ?? jar.name, amount: amount, note: jar.name)) else { return }
        openURL(url) { opened in noUPIApp = !opened }
    }

    private func record() -> Bool {
        guard let amount else { return false }
        let entry = JarEntry(jarID: jar.id, amount: amount, kind: useMonthly ? .monthly : .custom, date: date, accountID: accountID,
                             reference: reference.isEmpty ? nil : reference, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        return store.update { $0.entries.append(entry) }
    }
}

struct TakeForm: View {
    @EnvironmentObject private var store: PhoneStore
    let jar: Jar
    let available: Paise
    @ViewState private var text = ""
    @ViewState private var date = Date()
    @ViewState private var note = ""
    @ViewState private var accountID: UUID?

    init(jar: Jar, available: Paise) {
        self.jar = jar
        self.available = available
        _accountID = ViewState(initialValue: jar.accountID)
    }

    private var amount: Paise? { Money.parse(text).flatMap { $0 <= available ? $0 : nil } }

    var body: some View {
        FormSheet(title: "Take out of \(jar.name)", confirm: "Take out", disabled: amount == nil, action: {
            guard let amount else { return false }
            return store.update { $0.entries.append(JarEntry(jarID: jar.id, amount: amount, kind: .withdrawal, date: date, accountID: accountID, note: note.trimmingCharacters(in: .whitespacesAndNewlines))) }
        }) {
            Section { AmountField(text: $text) } footer: {
                let tooMuch = (Money.parse(text) ?? 0) > available
                AmountText(tooMuch ? "This jar only has \(Money.format(available))." : "\(Money.format(available)) in this jar").foregroundStyle(tooMuch ? Theme.spent : .secondary)
            }
            Section {
                AccountPicker(title: "Goes back to", selection: $accountID)
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                TextField("Note", text: $note)
            }
        }
    }
}

struct JarForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let jar: Jar?
    @ViewState private var name: String
    @ViewState private var goal: String
    @ViewState private var monthly: String
    @ViewState private var accountID: UUID?
    @ViewState private var bankID: UUID?
    @ViewState private var upiID: String
    @ViewState private var payee: String
    @ViewState private var color: String
    @ViewState private var confirmDelete = false

    init(jar: Jar?) {
        self.jar = jar
        _name = ViewState(initialValue: jar?.name ?? "")
        _goal = ViewState(initialValue: jar.map { Money.plain($0.goal) } ?? "")
        _monthly = ViewState(initialValue: jar?.monthly.map { Money.plain($0) } ?? "")
        _accountID = ViewState(initialValue: jar?.accountID)
        _bankID = ViewState(initialValue: jar?.bankID)
        _upiID = ViewState(initialValue: jar?.upiID ?? "")
        _payee = ViewState(initialValue: jar?.payeeName ?? "")
        _color = ViewState(initialValue: jar?.color ?? Theme.jarColors[0].name)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedUPI: String { upiID.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var upiOK: Bool { trimmedUPI.isEmpty || UPI.isValidID(trimmedUPI) }
    private var bankHint: String {
        let past = jar.map { store.data.entries(for: $0.id).filter { $0.kind != .withdrawal }.count } ?? 0
        return bankID == jar?.bankID || past == 0 ? "The to account is where this jar's money is kept. The money counts there, and self transfers to the jar show it."
            : "Saving also updates the \(past) self transfer\(past == 1 ? "" : "s") already made to this jar."
    }

    var body: some View {
        FormSheet(title: jar == nil ? "New jar" : "Edit jar", confirm: jar == nil ? "Make" : "Save",
                  disabled: trimmedName.isEmpty || Money.parse(goal) == nil || !(monthly.isEmpty || Money.parse(monthly) != nil) || !upiOK, action: save) {
            Section {
                TextField("Name", text: $name)
                LabeledContent("Goal") { TextField("Goal in rupees", text: $goal, prompt: Text("₹50,000")).labelsHidden().multilineTextAlignment(.trailing).amountKeyboard().modifier(AmountMask(store: store, text: goal)) }
                LabeledContent("Monthly") { TextField("Monthly amount in rupees", text: $monthly, prompt: Text("Optional")).labelsHidden().multilineTextAlignment(.trailing).amountKeyboard().modifier(AmountMask(store: store, text: monthly)) }
                Picker("Colour", selection: $color) { ForEach(Theme.jarColors, id: \.name) { Text($0.name.capitalized).tag($0.name) } }
            }
            Section {
                AccountPicker(title: "Usually from", selection: $accountID)
                AccountPicker(title: "To account", selection: $bankID)
            } footer: { Text(bankHint) }
            Section {
                TextField("UPI ID", text: $upiID, prompt: Text("UPI ID (optional)")).plainTyping()
                if !trimmedUPI.isEmpty { TextField("Name on the UPI account", text: $payee) }
            } footer: { if !upiOK { Text("That isn't a UPI ID. It looks like name@bank.").foregroundStyle(Theme.spent) } }
            if jar != nil { Button("Delete jar", role: .destructive) { confirmDelete = true }.foregroundStyle(Theme.spent) }
        }
        .confirmationDialog("Delete “\(jar?.name ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete jar", role: .destructive) { if let jar, store.update({ $0.deleteJar(jar.id) }) { dismiss() } }
        } message: { Text(store.mac == nil ? "Its history is deleted too." : "Its history is deleted too, here and on your Mac.") }
    }

    private func save() -> Bool {
        guard let goal = Money.parse(goal) else { return false }
        var result = jar ?? Jar(name: "", goal: goal)
        result.name = trimmedName
        result.goal = goal
        result.monthly = Money.parse(monthly)
        result.accountID = accountID
        result.bankID = bankID
        result.upiID = trimmedUPI.isEmpty ? nil : trimmedUPI
        let person = payee.trimmingCharacters(in: .whitespacesAndNewlines)
        result.payeeName = trimmedUPI.isEmpty || person.isEmpty ? nil : person
        result.color = color
        return store.update { d in
            if let i = d.jars.firstIndex(where: { $0.id == result.id }) { d.jars[i] = result } else { d.jars.append(result) }
        }
    }
}
