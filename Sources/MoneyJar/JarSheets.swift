import CoreImage.CIFilterBuiltins
import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct JarEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let jar: Jar?
    @ViewState private var name: String
    @ViewState private var goal: String
    @ViewState private var hasMonthly: Bool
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
        _hasMonthly = ViewState(initialValue: jar?.monthly != nil)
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
        return bankID == jar?.bankID || past == 0 ? "This jar's money counts in this account, and self transfers to the jar show it." : "Saving also updates the \(past) self transfer\(past == 1 ? "" : "s") already made to this jar."
    }
    private var ready: Bool {
        !trimmedName.isEmpty && Money.parse(goal) != nil && (!hasMonthly || Money.parse(monthly) != nil) && upiOK
    }

    var body: some View {
        SheetFrame(title: jar == nil ? "New jar" : "Edit jar", width: 540,
                   buttons: SheetButtons(confirm: jar == nil ? "Make jar" : "Save", disabled: !ready,
                                         delete: jar == nil ? nil : { confirmDelete = true }, cancel: { dismiss() }, action: save)) {
            HStack(alignment: .top, spacing: 22) {
                VStack(spacing: 14) {
                    JarPicture(level: 0.6, color: Theme.jar(color)).frame(height: 116)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 3), spacing: 6) {
                        ForEach(Theme.jarColors, id: \.name) { option in
                            Button { color = option.name } label: {
                                Circle().fill(option.color).frame(width: 24, height: 24)
                                    .overlay { if color == option.name { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.name.capitalized)
                            .accessibilityAddTraits(color == option.name ? .isSelected : [])
                        }
                    }
                }
                .frame(width: 100)
                VStack(spacing: 16) {
                    Field(label: "Name") { TextBox(label: "Name", text: $name, prompt: "Goa trip") }
                    Field(label: "Goal amount") { AmountBox(label: "Goal amount", text: $goal, prompt: "₹60,000") }
                    Toggle("Save a fixed amount every month", isOn: $hasMonthly).frame(maxWidth: .infinity, alignment: .leading)
                    if hasMonthly { Field(label: "Monthly amount") { AmountBox(label: "Monthly amount", text: $monthly, prompt: "₹5,000") } }
                }
            }
            Field(label: "Money usually comes from") { AccountChips(selection: $accountID) }
            Field(label: "To account, where the money is kept", hint: bankHint) { AccountChips(selection: $bankID) }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "UPI ID to pay", hint: upiOK ? "Optional. Shows a QR code when you put money in." : "A UPI ID looks like name@bank.", isError: !upiOK) {
                    TextBox(label: "UPI ID", text: $upiID, prompt: "name@bank")
                }
                Field(label: "Name on that account") { TextBox(label: "Name on that account", text: $payee, prompt: "As shown in the UPI app") }
                    .disabled(trimmedUPI.isEmpty).opacity(trimmedUPI.isEmpty ? 0.5 : 1)
            }
        }
        .confirmationDialog("Delete “\(jar?.name ?? "")”?", isPresented: $confirmDelete) {
            Button("Delete jar", role: .destructive) {
                guard let jar, store.update({ $0.deleteJar(jar.id) }) else { return }
                dismiss()
                store.openJarID = nil
            }
        } message: { Text("This also deletes its \(jar.map { store.data.entries(for: $0.id).count } ?? 0) history entries, including the self transfers in Transactions. It can't be undone.") }
    }

    private func save() {
        guard ready, let goalAmount = Money.parse(goal) else { return }
        var result = jar ?? Jar(name: "", goal: 0)
        result.name = trimmedName
        result.goal = goalAmount
        result.monthly = hasMonthly ? Money.parse(monthly) : nil
        result.accountID = accountID
        result.bankID = bankID
        result.upiID = trimmedUPI.isEmpty ? nil : trimmedUPI
        let holder = payee.trimmingCharacters(in: .whitespacesAndNewlines)
        result.payeeName = holder.isEmpty ? nil : holder
        result.color = color
        let saved = store.update { data in
            if let i = data.jars.firstIndex(where: { $0.id == result.id }) { data.jars[i] = result } else { data.jars.append(result) }
        }
        if saved { dismiss() }
    }
}

enum QRCode {
    static func image(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: .init(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: output.extent.size)
    }
}

/// The jar on the left previews the new level as the amount changes.
struct PutMoneySheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let jar: Jar
    @ViewState private var useMonthly: Bool
    @ViewState private var custom = ""
    @ViewState private var accountID: UUID?
    @ViewState private var date = Date()
    @ViewState private var reference = ""
    @ViewState private var note = ""
    @ViewState private var showingQR: Bool

    init(jar: Jar, startAtQR: Bool = false) {
        self.jar = jar
        _useMonthly = ViewState(initialValue: jar.monthly != nil)
        _accountID = ViewState(initialValue: jar.accountID)
        _showingQR = ViewState(initialValue: startAtQR)
    }

    private var amount: Paise? { useMonthly ? jar.monthly : Money.parse(custom) }
    private var paysByQR: Bool { showingQR && jar.upiID != nil && amount != nil }

    var body: some View {
        let after = max(store.data.saved(in: jar.id), 0) + (amount ?? 0)
        HStack(spacing: 0) {
            VStack(spacing: 16) {
                JarPicture(level: Double(after) / Double(max(jar.goal, 1)), color: Theme.jar(jar.color)).frame(height: 180)
                VStack(spacing: 2) {
                    Text(jar.name).font(.headline).lineLimit(1)
                    AmountText(amount == nil ? "\(Money.format(after)) so far" : "\(Money.format(after)) after this").fontWeight(.medium).monospacedDigit()
                    AmountText("of \(Money.format(jar.goal))").foregroundStyle(.secondary).monospacedDigit()
                    if let bank = store.data.account(jar.bankID) { Text("Goes to \(bank.title)").font(.callout).foregroundStyle(.secondary).lineLimit(1).padding(.top, 4) }
                }
            }
            .padding(24).frame(width: 220).frame(maxHeight: .infinity)
            .background(Theme.jar(jar.color).opacity(0.13))
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if paysByQR, let upi = jar.upiID, let amount { payment(upi, amount) } else { amountStep }
                }
                .padding(22)
                Spacer(minLength: 0)
                Divider()
                buttons
            }
            .frame(width: 460)
        }
        .frame(minHeight: 470)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.card)
    }

    @ViewBuilder private var buttons: some View {
        if paysByQR {
            HStack(spacing: 10) {
                Button("Back") { showingQR = false }.buttonStyle(.quiet)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
                Button("I've paid", action: record).buttonStyle(.primary).keyboardShortcut(.defaultAction).disabled(!Reference.isValid(reference))
            }
            .padding(18)
        } else if jar.upiID != nil {
            SheetButtons(confirm: "Show QR code", disabled: amount == nil, cancel: { dismiss() }) { showingQR = true }
        } else {
            SheetButtons(confirm: "Put money", disabled: amount == nil || !(reference.isEmpty || Reference.isValid(reference)),
                         cancel: { dismiss() }, action: record)
        }
    }

    private var amountStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Put money").font(.title2.weight(.bold))
            if let monthly = jar.monthly {
                HStack(spacing: 8) {
                    Chip(title: Money.format(monthly), detail: "Monthly amount", selected: useMonthly) { useMonthly = true }
                    Chip(title: "Another amount", detail: "Custom or lump sum", selected: !useMonthly) { useMonthly = false }
                }
            }
            if !useMonthly { BigAmountField(text: $custom) }
            Field(label: "From") { AccountChips(selection: $accountID) }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Date") {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().controlSize(.large).frame(height: 36)
                }
                Field(label: "Note") { TextBox(label: "Note", text: $note, prompt: "Optional") }
            }
            if jar.upiID == nil {
                Field(label: "Last 4 of UTR or transaction ID", hint: "To pay with a QR code, add a UPI ID to this jar.") { ReferenceBox(text: $reference) }
            }
        }
    }

    private func payment(_ upi: String, _ amount: Paise) -> some View {
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                AmountText("Pay \(Money.format(amount))").font(.title2.weight(.bold))
                Text("to \(upi)").foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let qr = QRCode.image(for: UPI.link(id: upi, payee: jar.payeeName ?? jar.name, amount: amount, note: jar.name)) {
                Image(nsImage: qr).interpolation(.none).resizable().frame(width: 200, height: 200)
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line) }
                    .accessibilityLabel("UPI QR code for \(Money.format(amount)) to \(upi)")
            }
            Text("Scan with any UPI app, then enter the reference it gives you.").foregroundStyle(.secondary)
            if amount > 1_00_000_00 { Label("Many banks limit UPI to ₹1,00,000 a day.", systemImage: "exclamationmark.triangle").font(.callout) }
            Field(label: "Last 4 of UTR or transaction ID") { ReferenceBox(text: $reference) }
        }
        .frame(maxWidth: .infinity)
    }

    private func record() {
        guard let amount else { return }
        let entry = JarEntry(jarID: jar.id, amount: amount, kind: useMonthly ? .monthly : .custom, date: date, accountID: accountID,
                             reference: reference.isEmpty ? nil : reference, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        if store.update({ $0.entries.append(entry) }) { dismiss() }
    }
}

struct TakeOutSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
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
    private var tooMuch: Bool { (Money.parse(text) ?? 0) > available }

    var body: some View {
        SheetFrame(title: "Take out of \(jar.name)", width: 520,
                   buttons: SheetButtons(confirm: "Take out", disabled: amount == nil, cancel: { dismiss() }) {
                       guard let amount else { return }
                       let entry = JarEntry(jarID: jar.id, amount: amount, kind: .withdrawal, date: date, accountID: accountID, note: note)
                       if store.update({ $0.entries.append(entry) }) { dismiss() }
                   }) {
            VStack(alignment: .leading, spacing: 6) {
                BigAmountField(text: $text)
                Footnote(tooMuch ? "This jar only has \(Money.format(available))." : "\(Money.format(available)) in this jar", isError: tooMuch)
            }
            Field(label: "Goes back to") { AccountChips(selection: $accountID) }
            HStack(alignment: .top, spacing: 14) {
                Field(label: "Date") {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().controlSize(.large).frame(height: 36)
                }
                Field(label: "Note") { TextBox(label: "Note", text: $note, prompt: "Optional") }
            }
        }
    }
}
