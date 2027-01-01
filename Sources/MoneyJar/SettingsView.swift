import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("autoLockMinutes") private var autoLock = 5
    @ViewState private var changingPIN = false

    var body: some View {
        Page(title: "Settings", scrolls: false, hasAmounts: false) {} content: {
        Form {
            Section("Security") {
                LabeledContent("PIN") { Button("Change…") { changingPIN = true } }
                if AppStore.touchIDAvailable {
                    Toggle("Unlock with Touch ID", isOn: .init(get: { store.touchIDEnabled }, set: { store.setTouchID($0) }))
                }
                Picker("Lock after", selection: $autoLock) {
                    ForEach([1, 5, 15, 30], id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                }
            }
            ReminderSettings(reminders: store.reminders)
            NamedItemsSection(title: "Expense categories", singular: "category", items: store.data.categories,
                              uses: { id in store.data.expenses.filter { $0.categoryID == id }.count },
                              write: { change in store.update { change(&$0.categories) } },
                              delete: { id in store.update { $0.deleteCategory(id) } })
            NamedItemsSection(title: "Income sources", singular: "source", items: store.data.incomeSources,
                              uses: { id in store.data.incomes.filter { $0.sourceID == id }.count },
                              write: { change in store.update { change(&$0.incomeSources) } },
                              delete: { id in store.update { $0.deleteIncomeSource(id) } })
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        }
        .sheet(isPresented: $changingPIN) { ChangePINSheet() }
    }
}

struct NamedItemsSection: View {
    let title: String
    let singular: String
    let items: [NamedItem]
    let uses: (UUID) -> Int
    let write: ((inout [NamedItem]) -> Void) -> Void
    let delete: (UUID) -> Void
    @ViewState private var newName = ""
    @ViewState private var toDelete: NamedItem?

    var body: some View {
        Section(title) {
            ForEach(items) { item in
                LabeledContent(item.name) {
                    Button { toDelete = item } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Delete \(item.name)").accessibilityLabel("Delete \(item.name)")
                }
            }
            HStack {
                TextField("Add a \(singular)", text: $newName, prompt: Text("Name")).onSubmit(add)
                Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .confirmationDialog("Delete \(toDelete?.name ?? "")?", isPresented: .init(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            presenting: toDelete) { item in
            Button("Delete \(singular)", role: .destructive) { delete(item.id) }
        } message: { item in
            let count = uses(item.id)
            Text(count == 0 ? "Nothing uses it." : "\(count) \(count == 1 ? "record uses" : "records use") it. They'll be kept without a \(singular).")
        }
    }

    private func add() {
        write { _ = AppData.addName(newName, to: &$0) }
        newName = ""
    }
}

struct ChangePINSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ViewState private var current = ""
    @ViewState private var pin = ""
    @ViewState private var again = ""
    @ViewState private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    SecureField("Current PIN", text: $current, prompt: Text("Required"))
                    SecureField("New PIN", text: $pin, prompt: Text("At least 6 digits"))
                    SecureField("New PIN again", text: $again, prompt: Text("Required"))
                } header: { Text("Change PIN") } footer: {
                    Footnote(PINRule.problem(pin: pin, again: again) ?? message ?? " ", isError: true)
                }
            }
            .formStyle(.grouped)
            SheetButtons(confirm: "Change PIN",
                         disabled: current.isEmpty || !PINRule.isValid(pin) || PINRule.isWeak(pin) || pin != again,
                         cancel: { dismiss() }) {
                message = store.changePIN(from: current, to: pin)
                if message == nil { dismiss() }
            }
        }
        .frame(width: 420, height: 270)
    }
}
