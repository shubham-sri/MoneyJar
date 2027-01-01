import MoneyJarCore
import MoneyJarUI
import SwiftUI

// MARK: Buttons

struct AppButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, danger }
    var kind: Kind = .secondary
    var wide = false

    func makeBody(configuration: Configuration) -> some View { Face(kind: kind, wide: wide, configuration: configuration) }

    private struct Face: View {
        let kind: Kind
        let wide: Bool
        let configuration: Configuration
        @ViewState private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.body.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(maxWidth: wide ? .infinity : nil, minHeight: 34)
                .foregroundStyle(kind == .primary ? Color.white : kind == .danger ? Theme.spent : Color.primary)
                .background(background, in: RoundedRectangle(cornerRadius: 9))
                .overlay { if kind == .secondary { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) } }
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(Color.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.12 : hovering ? 0.05 : 0))
                }
                .contentShape(RoundedRectangle(cornerRadius: 9))
                .opacity(enabled ? 1 : 0.45)
                .onHover { hovering = $0 }
        }

        private var background: Color {
            switch kind {
            case .primary: Theme.accentFill
            case .secondary: Theme.card
            case .quiet, .danger: .clear
            }
        }
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static var primary: AppButtonStyle { .init(kind: .primary) }
    static var secondary: AppButtonStyle { .init(kind: .secondary) }
    static var quiet: AppButtonStyle { .init(kind: .quiet) }
    static var danger: AppButtonStyle { .init(kind: .danger) }
}

struct TextLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.medium).foregroundStyle(Theme.accent).opacity(configuration.isPressed ? 0.6 : 1).contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == TextLinkStyle {
    static var textLink: TextLinkStyle { .init() }
}

// MARK: Layout

/// Every screen: a title row with its actions, then scrolling content.
struct Page<Actions: View, Content: View>: View {
    @EnvironmentObject private var store: AppStore
    let title: String
    var scrolls = true
    var back: (() -> Void)?
    /// Pages without amounts, such as Settings, don't need the eye button.
    var hasAmounts = true
    @ViewBuilder let actions: Actions
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let back {
                    Button(action: back) { Image(systemName: "chevron.left") }.buttonStyle(.secondary)
                        .keyboardShortcut("[").help("Back (⌘[)").accessibilityLabel("Back")
                }
                Text(title).font(.system(size: 26, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 16)
                actions
                if hasAmounts { EyeButton(store: store).buttonStyle(.secondary) }
            }
            .frame(height: 40)
            .padding(.horizontal, 28)
            .padding(.top, 8)
            .padding(.bottom, 16)
            if scrolls {
                ScrollView {
                    content.padding(.horizontal, 28).padding(.bottom, 28)
                        .frame(maxWidth: 1240, alignment: .leading)
                        .frame(maxWidth: .infinity)
                }
            } else { content }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct Card<Content: View>: View {
    var title: String?
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                    if let detail { AmountText(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
    }
}

struct EmptyPanel: View {
    let symbol: String
    let title: String
    let message: String
    let button: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(Theme.accent)
            VStack(spacing: 4) {
                Text(title).font(.title3.weight(.semibold))
                Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            }
            Button(button, action: action).buttonStyle(.primary)
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }
}

/// Lays children out left to right, wrapping like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(.init(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (.init(width: widest, height: y + row), points)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? 480, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(bounds.width, subviews).points) {
            view.place(at: .init(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}

// MARK: Form pieces

struct Field<Content: View>: View {
    let label: String
    var hint: String?
    var isError = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout.weight(.medium))
            content
            if let hint { Footnote(hint, isError: isError).font(.callout) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A smaller box for an amount, such as a jar's goal.
struct AmountBox: View {
    @EnvironmentObject private var store: AppStore
    let label: String
    @Binding var text: String
    var prompt = ""

    var body: some View { TextBox(label: label, text: $text, prompt: prompt).modifier(AmountMask(store: store, text: text)) }
}

struct TextBox: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var secure = false

    var body: some View {
        Group {
            if secure { SecureField(label, text: $text, prompt: Text(prompt)) } else { TextField(label, text: $text, prompt: Text(prompt)) }
        }
        .textFieldStyle(.plain)
        .labelsHidden()
        .padding(.horizontal, 11)
        .frame(height: 36)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
    }
}

struct BigAmountField: View {
    @EnvironmentObject private var store: AppStore
    @Binding var text: String
    var autofocus = true
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("₹").foregroundStyle(.secondary)
            TextField("Amount in rupees", text: $text, prompt: Text("0")).textFieldStyle(.plain).labelsHidden().monospacedDigit().focused($focused)
                .modifier(AmountMask(store: store, text: text))
            Spacer(minLength: 0)
        }
        .font(.system(size: 38, weight: .semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(focused ? Theme.accent : Theme.line, lineWidth: focused ? 2 : 1) }
        .onAppear { if autofocus { focused = true } }
    }
}

struct ReferenceBox: View {
    @Binding var text: String

    var body: some View {
        TextBox(label: "Last 4 of UTR or transaction ID", text: $text, prompt: "4821")
            .onChange(of: text) { _, new in text = Reference.clean(new) }
    }
}

struct Chip: View {
    let title: String
    var detail: String?
    var symbol: String?
    let selected: Bool
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol).font(.callout).frame(width: 16) }
                VStack(alignment: .leading, spacing: 1) {
                    AmountText(title).fontWeight(.medium)
                    if let detail { Text(detail).font(.caption).opacity(0.75) }
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(minHeight: detail == nil ? 32 : 44)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Theme.accentFill : hovering ? Theme.line : Theme.well, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Choose one name, or add a new one without leaving the form.
struct NameChips: View {
    let addTitle: String
    let items: [NamedItem]
    var symbol: ((String) -> String)?
    @Binding var selection: UUID?
    let add: (String) -> UUID?
    @ViewState private var adding = false
    @ViewState private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        FlowLayout {
            ForEach(items) { item in
                Chip(title: item.name, symbol: symbol?(item.name), selected: selection == item.id) { selection = selection == item.id ? nil : item.id }
            }
            if adding {
                HStack(spacing: 6) {
                    TextField(addTitle, text: $name, prompt: Text("Name")).textFieldStyle(.plain).frame(width: 120).focused($focused).onSubmit(commit)
                    Button("Add", action: commit).buttonStyle(.borderless).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button { close() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Cancel")
                }
                .padding(.horizontal, 11).frame(height: 32)
                .background(Theme.well, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.accent) }
                .onAppear { focused = true }
            } else {
                Chip(title: addTitle, symbol: "plus", selected: false) { adding = true }
            }
        }
    }

    private func commit() {
        guard let id = add(name) else { return }
        selection = id
        close()
    }

    private func close() { adding = false; name = "" }
}

struct AccountChips: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selection: UUID?
    @ViewState private var creating = false

    var body: some View {
        FlowLayout {
            ForEach(store.data.accounts) { account in
                Chip(title: account.title, detail: account.shortDetail, selected: selection == account.id) {
                    selection = selection == account.id ? nil : account.id
                }
            }
            Chip(title: "New account", detail: store.data.accounts.isEmpty ? nil : "Add a bank", symbol: "plus", selected: false) { creating = true }
        }
        .sheet(isPresented: $creating) { AccountEditor(account: nil) { selection = $0 } }
    }
}

extension Account {
    var shortDetail: String { last4.map { "\(bank) ••\($0)" } ?? bank }
}

/// Explanatory text, always aligned to the left.
struct Footnote: View {
    let text: String
    var isError = false
    init(_ text: String, isError: Bool = false) { self.text = text; self.isError = isError }

    var body: some View {
        AmountText(text).foregroundStyle(isError ? Theme.spent : Color.secondary)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SheetButtons: View {
    /// Nil when there's nothing to confirm, only to cancel.
    let confirm: String?
    var disabled = false
    var delete: (() -> Void)?
    /// Nil when it's too late to cancel.
    let cancel: (() -> Void)?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let delete { Button("Delete", action: delete).buttonStyle(.danger) }
            Spacer()
            if let cancel { Button("Cancel", role: .cancel, action: cancel).buttonStyle(.secondary).keyboardShortcut(.cancelAction) }
            if let confirm { Button(confirm, action: action).buttonStyle(.primary).keyboardShortcut(.defaultAction).disabled(disabled) }
        }
        .padding(18)
        .background(Theme.card)
    }
}

/// A sheet with a title, padded content and a button row.
struct SheetFrame<Content: View>: View {
    let title: String
    var width: CGFloat = 520
    let buttons: SheetButtons
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title2.weight(.bold)).padding([.horizontal, .top], 22).padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 18) { content }.padding(.horizontal, 22).padding(.bottom, 22)
            Divider()
            buttons
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.card)
    }
}

struct MonthStepper: View {
    @EnvironmentObject private var store: AppStore
    @Binding var month: Date

    private var isLast: Bool { Calendar.current.compare(month, to: store.data.lastMonth(), toGranularity: .month) != .orderedAscending }

    var body: some View {
        HStack(spacing: 0) {
            Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 32, height: 34).contentShape(Rectangle()) }
                .help("Previous month").accessibilityLabel("Previous month")
            Text(month.formatted(.dateTime.month(.wide).year())).fontWeight(.medium).frame(width: 128)
            Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 32, height: 34).contentShape(Rectangle()) }
                .help("Next month").accessibilityLabel("Next month").disabled(isLast)
        }
        .buttonStyle(.plain)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
    }

    private func shift(_ n: Int) { month = Calendar.current.date(byAdding: .month, value: n, to: month) ?? month }
}

/// Horizontal bars on one scale, with the amount at the end of each row.
struct BarList: View {
    /// Redraws the amounts when the eye hides or shows them.
    @EnvironmentObject private var store: AppStore
    let items: [AmountByName]
    let color: Color
    var symbol: ((String) -> String)?
    var help: ((AmountByName) -> String)?
    var action: ((AmountByName) -> Void)?

    var body: some View {
        let largest = Double(max(items.first?.amount ?? 1, 1))
        VStack(spacing: 12) {
            ForEach(items) { item in
                Button { action?(item) } label: {
                    VStack(spacing: 5) {
                        HStack(spacing: 8) {
                            if let symbol { Image(systemName: symbol(item.name)).foregroundStyle(.secondary).frame(width: 18) }
                            Text(item.name).lineLimit(1)
                            Spacer()
                            AmountText(Money.format(item.amount)).monospacedDigit().fontWeight(.medium)
                        }
                        GeometryReader { g in
                            UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4).fill(color)
                                .frame(width: max(3, g.size.width * Double(item.amount) / largest))
                        }
                        .frame(height: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(action != nil || help != nil)
                .help(help?(item) ?? "")
            }
        }
    }
}
