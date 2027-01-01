import MoneyJarCore
import MoneyJarUI
import SwiftUI

/// Opens the right form for whatever is being added or edited.
struct ComposerSheet: View {
    let composer: Composer
    var body: some View {
        switch composer {
        case .newTransfer: TransferEditor(transfer: nil)
        case .transfer(let t): TransferEditor(transfer: t)
        case .jarEntry(let e): JarEntryEditor(entry: e)
        default: TransactionEditor(composer)
        }
    }
}

struct TransferEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let transfer: Transfer?
    @ViewState private var amount: String
    @ViewState private var fromID: UUID?
    @ViewState private var toID: UUID?
    @ViewState private var date: Date
    @ViewState private var reference: String
    @ViewState private var note: String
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
    private var ready: Bool { Money.parse(amount) != nil && fromID != nil && toID != nil && !same && (reference.isEmpty || Reference.isValid(reference)) }

    var body: some View {
        SheetFrame(title: transfer == nil ? "Add self transfer" : "Edit self transfer", width: 560,
                   buttons: SheetButtons(confirm: transfer == nil ? "Add transfer" : "Save", disabled: !ready,
                                         delete: transfer == nil ? nil : { confirmDelete = true }, cancel: { dismiss() }, action: save)) {
            BigAmountField(text: $amount)
            Field(label: "From") { AccountChips(selection: $fromID) }
            Field(label: "To", hint: same ? "Choose a different account from the one above." : nil, isError: same) { AccountChips(selection: $toID) }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Date") {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().controlSize(.large).frame(height: 36)
                }
                Field(label: "Last 4 of UTR or transaction ID", hint: "Optional") { ReferenceBox(text: $reference) }
            }
            Field(label: "Note") { TextBox(label: "Note", text: $note, prompt: "Optional") }
            Footnote("This moves the amount between your accounts here. It isn't counted as income or spending, and MoneyJar doesn't send the money.").font(.callout)
        }
        .confirmationDialog("Delete this transfer?", isPresented: $confirmDelete) {
            Button("Delete transfer", role: .destructive) { if store.update({ $0.transfers.removeAll { $0.id == transfer?.id } }) { dismiss() } }
        } message: { Text("This can't be undone.") }
    }

    private func save() {
        guard ready, let paise = Money.parse(amount) else { return }
        var result = Transfer(amount: paise, date: date, fromID: fromID, toID: toID, reference: reference.isEmpty ? nil : reference,
                              note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        if let transfer { result.id = transfer.id }
        if store.update({ $0.saveTransfer(result) }) { dismiss() }
    }
}

/// Changes money already put in or taken out of a jar.
struct JarEntryEditor: View {
    @EnvironmentObject private var store: AppStore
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
        guard let paise = Money.parse(amount), reference.isEmpty || Reference.isValid(reference) else { return nil }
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
        SheetFrame(title: takenOut ? "Edit money taken out" : "Edit self transfer", width: 560,
                   buttons: SheetButtons(confirm: "Save", disabled: result == nil || overdraws, delete: { confirmDelete = true }, cancel: { dismiss() }) {
                       if let result, store.update({ $0.saveEntry(result) }) { dismiss() }
                   }) {
            BigAmountField(text: $amount, autofocus: false)
            if overdraws { Footnote("The jar would hold less than nothing with this amount.", isError: true).font(.callout) }
            Field(label: takenOut ? "Goes back to" : "From") { AccountChips(selection: $accountID) }
            Field(label: takenOut ? "Taken out of" : "To", hint: "To change the account this jar is kept in, edit the jar.") {
                Text([jar?.name, store.data.account(jar?.bankID).map { "kept in \($0.title)" }].compactMap { $0 }.joined(separator: ", "))
            }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Date") {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().controlSize(.large).frame(height: 36)
                }
                Field(label: "Last 4 of UTR or transaction ID", hint: "Optional") { ReferenceBox(text: $reference) }
            }
            Field(label: "Note") { TextBox(label: "Note", text: $note, prompt: "Optional") }
        }
        .confirmationDialog("Delete this entry?", isPresented: $confirmDelete) {
            Button("Delete entry", role: .destructive) { if store.update({ $0.entries.removeAll { $0.id == entry.id } }) { dismiss() } }
        } message: { Text("It's removed from the jar's history and from Transactions.") }
    }
}
