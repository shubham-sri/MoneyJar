import MoneyJarCore
import MoneyJarUI
import SwiftUI
#if os(iOS)
import UIKit
#endif

@MainActor
public final class PhoneStore: VaultStore {
    enum SyncStatus: Equatable { case idle, syncing, synced(Date), failed(String) }

    @Published private(set) var syncStatus = SyncStatus.idle
    /// Records changed by the last sync that brought anything.
    @Published private(set) var received = 0
    @Published var tab = Tab.overview
    /// A form opened by `QuickAdd`, over whichever tab is showing.
    @Published var quickAdd: Composer?
    enum Tab { case overview, transactions, jars, payments, settings }
    let reminders: Reminders
    private var syncAgain = false
    private var pendingSync: Task<Void, Never>?

    public override init(folder: URL? = nil) {
        // Checks run against a temporary folder and must not schedule anything.
        reminders = Reminders(active: folder == nil)
        super.init(folder: folder)
    }

    public override func didUnlock() { scheduleReminders() }
    public override func didStartOver() { reminders.schedule(for: AppData()) }

    func askForReminders() {
        let data = shown, reminders = reminders
        Task { await reminders.ask(thenSchedule: data) }
    }

    /// The iPhone connects to one Mac.
    var mac: SyncPeer? { peers.first }

    /// The expenses to list. Totals still count the ones left out.
    func listed(_ expenses: [Expense]) -> [Expense] {
        expenses.filter { e in e.emi.map { !hiddenEMIs.hides($0.loanID) } ?? true }
    }

    func scheduleReminders() { reminders.schedule(for: shown) }
    /// The data without hidden EMIs, for everything that shows EMIs.
    var shown: AppData {
        var shown = data
        shown.loans.removeAll { hiddenEMIs.hides($0.id) }
        return shown
    }

    static var deviceName: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        "iPhone"
        #endif
    }

    public override func didLock() {
        pendingSync?.cancel()
        syncStatus = .idle
        received = 0
        syncAgain = false
    }

    /// A moment's wait, so several quick changes go together.
    public override func dataChanged(bySync: Bool) {
        scheduleReminders()
        guard !bySync, mac != nil else { return }
        pendingSync?.cancel()
        pendingSync = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await syncNow() }
        }
    }

    /// Returns a message if it didn't work.
    func connect(_ link: PairingLink, secret: String) async -> String? {
        guard let device = contents.sync?.deviceID else { return nil }
        do {
            let peer = try await SyncClient.pair(link, secret: secret, device: device, deviceName: Self.deviceName)
            guard phase == .unlocked else { return "MoneyJar was locked. Try again." }
            for old in peers { removePeer(old.id) }
            guard addPeer(peer) else { return "The connection wasn't saved." }
            Task { await syncNow() }
            return nil
        } catch { return error.localizedDescription }
    }

    func disconnect() {
        peers.forEach { removePeer($0.id) }
        syncStatus = .idle
    }

    func syncNow() async {
        guard mac != nil else { return }
        guard syncStatus != .syncing else { syncAgain = true; return }
        syncStatus = .syncing
        repeat {
            syncAgain = false
            guard let mac, let device = contents.sync?.deviceID else { syncStatus = .idle; return }
            // Locking, or connecting to another Mac, makes the answer to this call useless.
            var isCurrent: Bool { phase == .unlocked && self.mac?.id == mac.id }
            do {
                let sent = snapshot
                let answer = try await SyncClient.sync(sent, with: mac, device: device)
                guard phase == .unlocked else { return }
                guard isCurrent else { syncAgain = true; continue }
                if answer.hidden != hiddenEMIs {
                    setHiddenEMIsHere(answer.hidden)
                    scheduleReminders()
                }
                if let theirs = answer.snapshot {
                    // Something may have been added here while waiting; merging keeps it, and sends it next.
                    let result = snapshot.merged(with: theirs)
                    let changes = SyncSnapshot.changeCount(sent.data, theirs.data)
                    guard saveSynced(result, with: mac.id) else { syncStatus = .failed("The changes weren't saved."); return }
                    if changes > 0 { received = changes }
                    if result.digest != theirs.digest { syncAgain = true }
                }
                syncStatus = .synced(Date())
            } catch {
                guard phase == .unlocked else { return }
                guard isCurrent else { syncAgain = true; continue }
                syncStatus = .failed(error.localizedDescription)
                return
            }
        } while syncAgain
    }

    /// Runs while the app is open, which is how changes made on the Mac arrive.
    func keepSyncing() async {
        while !Task.isCancelled {
            await syncNow()
            try? await Task.sleep(for: .seconds(15))
        }
    }
}
