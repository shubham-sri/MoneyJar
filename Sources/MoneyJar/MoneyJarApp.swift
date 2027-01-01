import AppKit
import MoneyJarCore
import MoneyJarUI
import SwiftUI
import UserNotifications

@main
struct MoneyJarApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        Window("MoneyJar", id: "main") {
            RootView()
                .environmentObject(store)
                .tint(Theme.accent)
                .frame(minWidth: 1020, minHeight: 640)
                .onAppear { delegate.store = store }
        }
        .defaultSize(width: 1200, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Expense") { store.composer = .new(.expense) }.keyboardShortcut("n").disabled(store.phase != .unlocked)
                Button("Add Income") { store.composer = .new(.income) }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(store.phase != .unlocked)
            }
            CommandGroup(after: .newItem) {
                Button("Add Self Transfer") { store.composer = .newTransfer }.keyboardShortcut("t", modifiers: [.command, .shift]).disabled(store.phase != .unlocked)
            }
            CommandGroup(after: .appInfo) {
                Button(store.revealed ? "Hide Amounts" : "Show Amounts") { if store.revealed { store.hide() } else { store.reveal() } }
                    .keyboardShortcut("e")
                    .disabled(store.phase != .unlocked)
                Button("Lock MoneyJar") { store.lock() }
                    .keyboardShortcut("l")
                    .disabled(store.phase != .unlocked)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var store: AppStore? { didSet { showPaymentIfAsked() } }
    private var openedReminder: String?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["MONEYJAR_SNAPSHOTS"] {
            Task {
                await Snapshots.run(into: URL(fileURLWithPath: folder))
                exit(0)
            }
            return
        }
        #endif
        if Reminders.supported { UNUserNotificationCenter.current().delegate = self }
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { event in
            MainActor.assumeIsolated { self.store?.noteActivity() }
            return event
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { self.store?.lockIfIdle() }
        }
        let lock: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { self.store?.lock() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lock)
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: lock)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Clicking a reminder leads to its page, after unlocking if needed.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier
        await MainActor.run {
            openedReminder = id
            showPaymentIfAsked()
        }
    }

    private func showPaymentIfAsked() {
        guard let id = openedReminder, let store else { return }
        openedReminder = nil
        store.openLoanID = nil
        store.section = id.hasPrefix(RecurringDue.idPrefix) ? .recurring : .emis
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MONEYJAR_SNAPSHOTS"] != nil { return false }
        #endif
        return true
    }
}

struct RootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Group {
            switch store.phase {
            case .setup: SetupView()
            case .locked: LockView()
            case .unlocked: MainView()
            }
        }
        .alert("Something went wrong", isPresented: .init(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
            Button("OK") {}
        } message: { Text(store.alert ?? "") }
    }
}

struct MainView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            Group {
                switch store.section {
                case .overview: OverviewView()
                case .transactions: TransactionsView()
                case .jars: JarsView()
                case .emis: EMIsView()
                case .recurring: RecurringView()
                case .analytics: AnalyticsView()
                case .accounts: AccountsView()
                case .sync: SyncView()
                case .backup: BackupView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.page.ignoresSafeArea())
        .sheet(item: $store.composer) { ComposerSheet(composer: $0) }
        .sheet(isPresented: $store.askingPIN) { RevealPINSheet(store: store) }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                JarPicture(level: 0.55, color: Theme.marigold).frame(height: 30)
                Text("MoneyJar").font(.title3.weight(.bold)).foregroundStyle(.white)
            }
            .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 20)
            ForEach(Array(AppStore.Section.allCases.enumerated()), id: \.element) { index, section in
                if section == .accounts { Color.clear.frame(height: 14) }
                SidebarButton(title: section.rawValue, symbol: section == .jars ? nil : section.symbol, selected: store.section == section,
                              badge: section == .emis ? store.data.emisNeedingAttention().count : section == .recurring ? store.data.recurringNeedingAttention().count : 0) {
                    if section == .jars { store.openJarID = nil }
                    if section == .emis { store.openLoanID = nil }
                    if section == .transactions { store.filter = .init() }
                    store.section = section
                }
                .keyboardShortcut(KeyEquivalent(Character("\((index + 1) % 10)")))
            }
            Spacer()
            SidebarButton(title: "Lock", symbol: "lock", selected: false) { store.lock() }.help("Lock MoneyJar (⌘L)")
        }
        .padding(12)
        .frame(width: 208)
        .background(Theme.sidebar.ignoresSafeArea())
    }
}

struct SidebarButton: View {
    let title: String
    /// nil draws a small jar.
    let symbol: String?
    let selected: Bool
    var badge = 0
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Group {
                    if let symbol { Image(systemName: symbol) } else { JarIcon() }
                }
                .frame(width: 20)
                Text(title).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 0)
                if badge > 0 {
                    Text("\(badge)").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Color(hex: 0x0E3B34))
                        .frame(minWidth: 20, minHeight: 20).background(Theme.marigold, in: Capsule())
                        .accessibilityLabel("\(badge) due soon or overdue")
                }
            }
            .foregroundStyle(.white.opacity(selected ? 1 : 0.8))
            .padding(.horizontal, 12).frame(height: 36)
            .background(.white.opacity(selected ? 0.16 : hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
