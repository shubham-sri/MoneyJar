import MoneyJarCore
import MoneyJarUI
import SwiftUI

/// Opens the right form for whatever is being added or edited.
struct ComposerSheet: View {
    let composer: Composer
    var body: some View {
        switch composer {
        case .newTransfer: TransferForm(transfer: nil)
        case .transfer(let t): TransferForm(transfer: t)
        case .jarEntry(let e): JarEntryForm(entry: e)
        default: TransactionForm(composer)
        }
    }
}

struct TransferForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let transfer: Transfer?
    @ViewState private var amount: String
    @ViewState private var fromID: UUID?
    @ViewState private var toID: UUID?
    @ViewState private var date: Date
    @ViewState private var reference: String
    @ViewState private var note: String
    @ViewState private var addingAccount = false
    @ViewState private var confirmDelete = false

    init(transfer: Transfer?) {
        self.transfer = transfer
        _amount = ViewState(initialValue: transfer.map { Money.plain($0.amount) } ?? "")
        _fromID = ViewState(initialValue: transfer?.fromID)
        _toID = ViewState(initialValue: transfer?.toID)
        _date = ViewState(initialValue: transfer?.date ?? Date())
        _reference = ViewState(initialValue: transfer?.reference ?? "")
        _note = ViewState(initialValue: transfer?.note ?? "")
    }

    private var same: Bool { fromID != nil && fromID == toID }
    private var ready: Bool { Money.parse(amount) != nil && fromID != nil && toID != nil && !same && ReferenceField.isFine(reference) }

    var body: some View {
        FormSheet(title: transfer == nil ? "Self transfer" : "Edit self transfer", confirm: transfer == nil ? "Add" : "Save", disabled: !ready, action: save) {
            Section { AmountField(text: $amount) }
            Section {
                AccountPicker(title: "From", selection: $fromID)
                AccountPicker(title: "To", selection: $toID)
                if store.data.accounts.count < 2 { Button("Add an account") { addingAccount = true } }
            } footer: {
                if same { Text("Choose two different accounts.").foregroundStyle(Theme.spent) }
                else { Text("Moves the amount between your accounts here. It isn't counted as income or spending, and MoneyJar doesn't send the money.") }
            }
            Section {
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                TextField("Note", text: $note)
                ReferenceField(text: $reference)
            }
            if transfer != nil { Button("Delete transfer", role: .destructive) { confirmDelete = true }.foregroundStyle(Theme.spent) }
        }
        .sheet(isPresented: $addingAccount) { AccountForm(account: nil) }
        .confirmationDialog("Delete this transfer?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete transfer", role: .destructive) { if store.update({ $0.transfers.removeAll { $0.id == transfer?.id } }) { dismiss() } }
        } message: { Text("This can't be undone.") }
    }

    private func save() -> Bool {
        guard ready, let paise = Money.parse(amount) else { return false }
        var result = Transfer(amount: paise, date: date, fromID: fromID, toID: toID, reference: reference.isEmpty ? nil : reference,
                              note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        if let transfer { result.id = transfer.id }
        return store.update { $0.saveTransfer(result) }
    }
}

/// Changes money already put in or taken out of a jar.
struct JarEntryForm: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let entry: JarEntry
    @ViewState private var amount: String
    @ViewState private var accountID: UUID?
    @ViewState private var date: Date
    @ViewState private var reference: String
    @ViewState private var note: String
    @ViewState private var confirmDelete = false

    init(entry: JarEntry) {
        self.entry = entry
        _amount = ViewState(initialValue: Money.plain(entry.amount))
        _accountID = ViewState(initialValue: entry.accountID)
        _date = ViewState(initialValue: entry.date)
        _reference = ViewState(initialValue: entry.reference ?? "")
        _note = ViewState(initialValue: entry.note)
    }

    private var result: JarEntry? {
        guard let paise = Money.parse(amount), ReferenceField.isFine(reference) else { return nil }
        var new = entry
        new.amount = paise
        new.accountID = accountID
        new.date = date
        new.reference = reference.isEmpty ? nil : reference
        new.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return new
    }

    var body: some View {
        let jar = store.data.jars.first { $0.id == entry.jarID }
        let takenOut = entry.kind == .withdrawal
        let overdraws = result.map(store.data.overdraws) ?? false
        FormSheet(title: takenOut ? "Edit money taken out" : "Edit self transfer", confirm: "Save", disabled: result == nil || overdraws, action: {
            guard let result else { return false }
            return store.update { $0.saveEntry(result) }
        }) {
            Section { AmountField(text: $amount) } footer: {
                if overdraws { Text("The jar would hold less than nothing with this amount.").foregroundStyle(Theme.spent) }
            }
            Section {
                AccountPicker(title: takenOut ? "Goes back to" : "From", selection: $accountID)
                LabeledContent(takenOut ? "Taken out of" : "To jar", value: jar?.name ?? "")
                if let bank = store.data.account(jar?.bankID) { LabeledContent("Kept in", value: bank.title) }
            } footer: { Text("To change the account this jar is kept in, edit the jar.") }
            Section {
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                TextField("Note", text: $note)
                ReferenceField(text: $reference)
            }
            Button("Delete entry", role: .destructive) { confirmDelete = true }.foregroundStyle(Theme.spent)
        }
        .confirmationDialog("Delete this entry?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete entry", role: .destructive) { if store.update({ $0.entries.removeAll { $0.id == entry.id } }) { dismiss() } }
        } message: { Text("It's removed from the jar's history and from Transactions.") }
    }
}
