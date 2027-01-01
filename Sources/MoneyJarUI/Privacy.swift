import SwiftUI

/// Shows a pill in place of an amount that was already in a form when it opened. Amounts typed since then stay visible.
public struct AmountMask: ViewModifier {
    @ObservedObject var store: VaultStore
    @State private var filled: Bool
    @State private var askingPIN = false

    public init(store: VaultStore, text: String) {
        self.store = store
        _filled = State(initialValue: !text.isEmpty)
    }

    public func body(content: Content) -> some View {
        Group {
            if filled && !store.revealed {
                Button { store.reveal { askingPIN = true } } label: {
                    HStack(spacing: 8) {
                        Text("0000").hidden().overlay { Capsule().fill(Theme.pill) }
                        Image(systemName: "eye.slash").imageScale(.small).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Amount hidden. Show your amounts")
            } else { content }
        }
        .sheet(isPresented: $askingPIN) { RevealPINSheet(store: store) }
    }
}

public struct EyeButton: View {
    @ObservedObject var store: VaultStore

    public init(store: VaultStore) { self.store = store }

    public var body: some View {
        Button { if store.revealed { store.hide() } else { store.reveal() } } label: {
            Image(systemName: store.revealed ? "eye" : "eye.slash")
        }
        .help(store.revealed ? "Hide amounts" : "Show amounts")
        .accessibilityLabel(store.revealed ? "Hide amounts" : "Show amounts")
    }
}

/// Used when there's no Face ID or Touch ID, or it didn't work.
public struct RevealPINSheet: View {
    @ObservedObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var message: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    public init(store: VaultStore) { self.store = store }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let wait = store.limiter.secondsLeft(now: timeline.date)
            VStack(spacing: 18) {
                Text("Show amounts").font(.title2.weight(.semibold))
                SecureField("PIN", text: $pin).textFieldStyle(.roundedBorder).focused($focused).onSubmit(show)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .disabled(busy || wait > 0)
                if let text = wait > 0 ? "Too many tries. Try again in \(wait) seconds." : message ?? store.revealProblem {
                    Text(text).font(.callout).foregroundStyle(Theme.spent).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 12) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.bordered)
                    Button("Show", action: show).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(Theme.accentFill)
                        .disabled(pin.isEmpty || busy || wait > 0)
                }
                .controlSize(.large)
            }
            .padding(28)
            .frame(maxWidth: 360)
        }
        .onAppear { focused = true }
        #if os(iOS)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Theme.page.ignoresSafeArea())
        .presentationDetents([.medium])
        #else
        .background(Theme.page)
        #endif
    }

    private func show() {
        guard !busy, !pin.isEmpty else { return }
        busy = true
        Task {
            message = await store.reveal(pin: pin)
            pin = ""
            busy = false
            if store.revealed { dismiss() } else { focused = true }
        }
    }
}
