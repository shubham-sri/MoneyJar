import MoneyJarCore
import MoneyJarUI
import SwiftUI
#if os(iOS)
import UserNotifications

/// Shows reminders while the app is open, and notes when one is tapped.
@MainActor
final class ReminderTaps: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderTaps()
    @Published var count = 0

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { count += 1 }
    }
}
#endif

/// The whole iPhone app. The Xcode project only wraps this in an `App`.
public struct PhoneRoot: View {
    @StateObject private var store = PhoneStore()
    @ObservedObject private var quickAdd = QuickAdd.shared
    @Environment(\.scenePhase) private var scene
    @ViewState private var leftAt: Date?

    public init() {
        #if os(iOS)
        // Set while launching, so a tap that opens the app isn't missed.
        UNUserNotificationCenter.current().delegate = ReminderTaps.shared
        #endif
    }

    /// The form to open now. It waits for unlocking, for the check below that may lock the app again, and for an open form to close.
    private var quickForm: QuickAdd.Form? {
        scene == .active && leftAt == nil && store.phase == .unlocked && quickAdd.openForms == 0 ? quickAdd.pending : nil
    }

    public var body: some View {
        PhoneScreens()
            .environmentObject(store)
            .onChange(of: quickForm, initial: true) { _, form in
                guard let form else { return }
                store.quickAdd = .new(isIncome: form == .income)
                quickAdd.pending = nil
            }
            .onChange(of: store.phase) { _, now in if now != .unlocked { store.quickAdd = nil; quickAdd.openForms = 0 } }
            #if os(iOS)
            .onReceive(ReminderTaps.shared.$count) { if $0 > 0 { store.tab = .payments } }
            #endif
            .overlay {
                // Keeps amounts out of the app switcher.
                if scene != .active && store.phase == .unlocked { Cover() }
            }
            .task(id: scene == .active && store.phase == .unlocked && store.mac != nil) {
                if scene == .active, store.phase == .unlocked, store.mac != nil { await store.keepSyncing() }
            }
            .onChange(of: scene) { _, now in
                switch now {
                case .background:
                    leftAt = Date()
                    store.hide()
                case .active:
                    // A minute's grace, so you can check a reference in your bank app halfway through a form.
                    if let leftAt, Date().timeIntervalSince(leftAt) > 60 { store.lock() }
                    leftAt = nil
                default: break
                }
            }
    }
}

private struct Cover: View {
    var body: some View {
        JarPicture(level: 0.55, color: Theme.marigold).frame(height: 120)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.sidebar.ignoresSafeArea())
    }
}

struct PhoneScreens: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        Group {
            switch store.phase {
            case .setup: SetupScreen()
            case .locked: LockScreen()
            case .unlocked: Tabs()
            }
        }
        .tint(Theme.accent)
        .alert("Something went wrong", isPresented: .init(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
            Button("OK") {}
        } message: { Text(store.alert ?? "") }
    }
}

struct Tabs: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        TabView(selection: $store.tab) {
            OverviewScreen().tabItem { Label("Overview", systemImage: "square.grid.2x2") }.tag(PhoneStore.Tab.overview)
            TransactionsScreen().tabItem { Label("Transactions", systemImage: "list.bullet.rectangle") }.tag(PhoneStore.Tab.transactions)
            JarsScreen().tabItem { Label("Jars", systemImage: "shippingbox") }.tag(PhoneStore.Tab.jars)
            LoansScreen().tabItem { Label("Payments", systemImage: "calendar.badge.clock") }.tag(PhoneStore.Tab.payments)
                .badge(store.shown.emisNeedingAttention().count + store.data.recurringNeedingAttention().count)
            SettingsScreen().tabItem { Label("Settings", systemImage: "gearshape") }.tag(PhoneStore.Tab.settings)
        }
        .sheet(isPresented: $store.askingPIN) { RevealPINSheet(store: store) }
        .sheet(item: $store.quickAdd) { ComposerSheet(composer: $0) }
    }
}

struct SetupScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ViewState private var pin = ""
    @ViewState private var again = ""
    @ViewState private var biometrics = VaultStore.touchIDAvailable
    @ViewState private var busy = false

    private var ready: Bool { PINRule.isValid(pin) && !PINRule.isWeak(pin) && pin == again && !busy }

    var body: some View {
        LockPage {
            VStack(spacing: 6) {
                Text("Create a PIN").font(.title.weight(.semibold))
                Text("It encrypts everything in MoneyJar on this iPhone. It can be different from the PIN on your Mac.")
                    .foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 12) {
                PINField(label: "PIN, at least 6 digits", text: $pin)
                PINField(label: "Type it again", text: $again)
                if let problem = PINRule.problem(pin: pin, again: again) { Text(problem).font(.callout).foregroundStyle(Theme.marigold) }
                if VaultStore.touchIDAvailable { Toggle("Also unlock with \(VaultStore.biometryName)", isOn: $biometrics).tint(Theme.received) }
            }
            WideButton(title: "Create PIN", disabled: !ready) {
                busy = true
                Task { await store.setUp(pin: pin, touchID: biometrics); busy = false }
            }
        }
    }
}

struct LockScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.scenePhase) private var scene
    @ViewState private var pin = ""
    @ViewState private var message: String?
    @ViewState private var busy = false
    @ViewState private var askStartOver = false
    @ViewState private var offered = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let wait = store.limiter.secondsLeft(now: timeline.date)
            LockPage {
                Text("MoneyJar is locked").font(.title.weight(.semibold))
                PINField(label: "PIN", text: $pin).disabled(busy || wait > 0)
                if wait > 0 { Text("Too many tries. Try again in \(wait) seconds.").foregroundStyle(Theme.marigold) }
                else if let message { Text(message).foregroundStyle(Theme.marigold).multilineTextAlignment(.center) }
                WideButton(title: "Unlock", disabled: pin.isEmpty || busy || wait > 0) {
                    run { let result = await store.unlock(pin: pin); pin = ""; return result }
                }
                if store.canUnlockWithTouchID {
                    Button { biometrics() } label: {
                        Label("Use \(VaultStore.biometryName)", systemImage: VaultStore.biometryName == "Face ID" ? "faceid" : "touchid").frame(minHeight: 44)
                    }
                    .disabled(busy)
                }
                Button("Forgot your PIN?") { askStartOver = true }.frame(minHeight: 44).foregroundStyle(.white.opacity(0.75))
            }
        }
        .onChange(of: scene, initial: true) { _, now in
            // Once per lock, and only when the app is in front.
            guard now == .active, !offered, store.canUnlockWithTouchID else { return }
            offered = true
            biometrics()
        }
        .confirmationDialog("Start over with a new PIN?", isPresented: $askStartOver, titleVisibility: .visible) {
            Button("Start over", role: .destructive) { store.startOver() }
        } message: {
            Text("A PIN can't be recovered. Starting over gives you an empty MoneyJar, which you can fill again by connecting to your Mac. Anything not synced yet can't be read without the old PIN.")
        }
    }

    private func biometrics() { run { await store.unlockWithTouchID() } }

    private func run(_ work: @escaping () async -> String?) {
        guard !busy else { return }
        busy = true
        Task { message = await work(); busy = false }
    }
}

private struct LockPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                JarPicture(level: 0.55, color: Theme.marigold).frame(height: 116).padding(.top, 48)
                content
            }
            .padding(.horizontal, 28).padding(.bottom, 28)
            .frame(maxWidth: 460).frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .background(Theme.sidebar.ignoresSafeArea())
    }
}

private struct PINField: View {
    let label: String
    @Binding var text: String

    var body: some View {
        SecureField(label, text: $text, prompt: Text(label).foregroundStyle(.white.opacity(0.6)))
            .textFieldStyle(.plain).labelsHidden().digitKeyboard()
            .padding(.horizontal, 14).frame(height: 48)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
    }
}

private struct WideButton: View {
    let title: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold).foregroundStyle(Color(hex: 0x0E3B34)).frame(maxWidth: .infinity, minHeight: 48)
                .background(Theme.marigold, in: RoundedRectangle(cornerRadius: 11)).opacity(disabled ? 0.45 : 1)
        }
        .buttonStyle(.plain).disabled(disabled)
    }
}
