import MoneyJarCore
import MoneyJarUI
import SwiftUI

/// A card centred on the brand colour, shared by setup and the lock screen.
struct LockPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(36)
            .frame(width: 420)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.sidebar.ignoresSafeArea())
    }
}

struct SetupView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var pin = ""
    @ViewState private var again = ""
    @ViewState private var touchID = AppStore.touchIDAvailable
    @ViewState private var busy = false

    private var ready: Bool { PINRule.isValid(pin) && !PINRule.isWeak(pin) && pin == again && !busy }

    var body: some View {
        VStack(spacing: 20) {
            JarPicture(level: 0.55, color: Theme.marigold).frame(height: 132)
            VStack(spacing: 6) {
                Text("Create a PIN").font(.title.weight(.semibold))
                Text("It encrypts everything you save in MoneyJar on this Mac.").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                SecureField("PIN, at least 6 digits", text: $pin)
                SecureField("Type it again", text: $again).onSubmit { create(thenRestore: false) }
                if let problem = PINRule.problem(pin: pin, again: again) {
                    Text(problem).font(.callout).foregroundStyle(Theme.spent)
                }
                if AppStore.touchIDAvailable { Toggle("Also unlock with Touch ID", isOn: $touchID) }
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .frame(width: 300)
            VStack(spacing: 10) {
                Button { create(thenRestore: false) } label: { Text("Create PIN").frame(width: 280) }
                    .buttonStyle(.primary)
                Button("Create PIN and restore a backup") { create(thenRestore: true) }.buttonStyle(.textLink)
            }
            .disabled(!ready)
        }
        .modifier(LockPanel())
    }

    private func create(thenRestore: Bool) {
        guard ready else { return }
        busy = true
        Task {
            store.section = thenRestore ? .backup : .jars
            await store.setUp(pin: pin, touchID: touchID)
            busy = false
        }
    }
}

struct LockView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var pin = ""
    @ViewState private var message: String?
    @ViewState private var busy = false
    @ViewState private var askStartOver = false
    @FocusState private var focused: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let wait = store.limiter.secondsLeft(now: timeline.date)
            VStack(spacing: 20) {
                JarPicture(level: 0.55, color: Theme.marigold).frame(height: 132)
                Text("MoneyJar is locked").font(.title.weight(.semibold))
                HStack {
                    SecureField("PIN", text: $pin)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit(unlock)
                    Button("Unlock", action: unlock).buttonStyle(.primary).disabled(pin.isEmpty)
                }
                .controlSize(.large)
                .frame(width: 280)
                .disabled(busy || wait > 0)

                Text(wait > 0 ? "Too many tries. Try again in \(wait) seconds." : (message ?? " "))
                    .font(.callout).foregroundStyle(Theme.spent)
                    .multilineTextAlignment(.center)
                    .frame(width: 320)

                if store.canUnlockWithTouchID {
                    Button { touch() } label: { Label("Use Touch ID", systemImage: "touchid") }.buttonStyle(.secondary).disabled(busy)
                }
                Button("Forgot your PIN?") { askStartOver = true }.buttonStyle(.textLink)
            }
            .modifier(LockPanel())
        }
        .onAppear {
            focused = true
            if store.canUnlockWithTouchID && NSApp.isActive { touch() }
        }
        .confirmationDialog("Start over with a new PIN?", isPresented: $askStartOver) {
            Button("Start over", role: .destructive) { store.startOver() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A PIN can't be recovered. If Touch ID is on, unlock with it instead. Starting over gives you an empty MoneyJar, where you can restore a backup. The locked data is set aside, not deleted.")
        }
    }

    private func unlock() {
        guard !busy, !pin.isEmpty else { return }
        busy = true
        Task {
            message = await store.unlock(pin: pin)
            pin = ""
            busy = false
            focused = true
        }
    }

    private func touch() {
        guard !busy else { return }
        busy = true
        Task {
            message = await store.unlockWithTouchID()
            busy = false
            focused = true
        }
    }
}
