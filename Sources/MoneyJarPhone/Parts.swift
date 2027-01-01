import MoneyJarCore
import MoneyJarUI
import SwiftUI

extension View {
    func amountKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        self
        #endif
    }

    func digitKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// For UPI IDs, references and codes.
    func plainTyping() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }

    func smallTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// The button at the top that shows or hides amounts.
    func eye(_ store: PhoneStore) -> some View {
        toolbar { ToolbarItem(placement: .primaryAction) { EyeButton(store: store) } }
    }

    /// The grouped list look, on MoneyJar's own page colour.
    func jarList() -> some View {
        #if os(iOS)
        listStyle(.insetGrouped).scrollContentBackground(.hidden).background(Theme.page.ignoresSafeArea())
        #else
        listStyle(.inset).scrollContentBackground(.hidden).background(Theme.page)
        #endif
    }
}

/// A form in a sheet: Cancel on the left, the action on the right.
struct FormSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let confirm: String
    var disabled = false
    /// Returns whether to close the sheet.
    let action: () -> Bool
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            Form { content }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden).background(Theme.page)
                .navigationTitle(title).smallTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button(confirm) { if action() { dismiss() } }.disabled(disabled) }
                }
        }
        .tint(Theme.accent)
        .onAppear { QuickAdd.shared.openForms += 1 }
        .onDisappear { QuickAdd.shared.openForms = max(0, QuickAdd.shared.openForms - 1) }
    }
}

struct AmountField: View {
    @EnvironmentObject private var store: PhoneStore
    @Binding var text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("₹").foregroundStyle(.secondary)
            TextField("Amount in rupees", text: $text, prompt: Text("0")).textFieldStyle(.plain).labelsHidden().monospacedDigit().amountKeyboard()
                .modifier(AmountMask(store: store, text: text))
        }
        .font(.system(size: 36, weight: .semibold))
    }
}

struct ReferenceField: View {
    @Binding var text: String

    var body: some View {
        LabeledContent("Reference") {
            TextField("Last 4 of UTR or transaction ID", text: $text, prompt: Text("Last 4 of UTR")).labelsHidden()
                .multilineTextAlignment(.trailing).plainTyping()
                .onChange(of: text) { _, new in text = Reference.clean(new) }
        }
    }

    static func isFine(_ text: String) -> Bool { text.isEmpty || Reference.isValid(text) }
}

struct AccountPicker: View {
    @EnvironmentObject private var store: PhoneStore
    let title: String
    @Binding var selection: UUID?

    var body: some View {
        Picker(title, selection: $selection) {
            Text("Not set").tag(UUID?.none)
            ForEach(store.data.accounts) { Text($0.title).tag(UUID?.some($0.id)) }
        }
    }
}

/// Choose a name from a list, or type a new one. A new name is added when the form is saved.
struct NamePicker: View {
    let title: String
    let items: [NamedItem]
    @Binding var selection: UUID?
    @Binding var newName: String
    @ViewState private var adding = false

    var body: some View {
        Picker(title, selection: .init(get: { adding ? Choice.new : .item(selection) }, set: { choice in
            switch choice {
            case .new: adding = true; selection = nil
            case .item(let id): adding = false; newName = ""; selection = id
            }
        })) {
            Text("Not set").tag(Choice.item(nil))
            ForEach(items) { Text($0.name).tag(Choice.item($0.id)) }
            Divider()
            Text("New…").tag(Choice.new)
        }
        if adding { TextField("New \(title.lowercased())", text: $newName) }
    }

    private enum Choice: Hashable { case item(UUID?), new }
}

struct IconTile: View {
    let symbol: String
    var color = Color.primary

    var body: some View {
        Image(systemName: symbol).foregroundStyle(color).frame(width: 36, height: 36).background(Theme.well, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

struct MoneyRow: View {
    /// Watched so the amount changes when it's hidden or shown.
    @EnvironmentObject private var store: PhoneStore
    let symbol: String
    let title: String
    let detail: String
    let amount: Paise
    var isIncome = false

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, color: isIncome ? Theme.accent : .primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            AmountText((isIncome ? "+" : "") + Money.format(amount)).fontWeight(.semibold).monospacedDigit().foregroundStyle(isIncome ? Theme.accent : .primary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct MonthBar: View {
    @EnvironmentObject private var store: PhoneStore
    @Binding var month: Date
    private var isLast: Bool { Calendar.current.compare(month, to: store.data.lastMonth(), toGranularity: .month) != .orderedAscending }

    var body: some View {
        HStack {
            step("chevron.left", "Previous month", -1)
            Spacer()
            Text(month.formatted(.dateTime.month(.wide).year())).fontWeight(.semibold)
            Spacer()
            step("chevron.right", "Next month", 1).disabled(isLast)
        }
    }

    private func step(_ symbol: String, _ label: String, _ change: Int) -> some View {
        Button { month = Calendar.current.date(byAdding: .month, value: change, to: month) ?? month } label: {
            Image(systemName: symbol).frame(width: 44, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).accessibilityLabel(label)
    }
}

struct Card<Content: View>: View {
    var title: String?
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                    if let detail { AmountText(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            content
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }
}
