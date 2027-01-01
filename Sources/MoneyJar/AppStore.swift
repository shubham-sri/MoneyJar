import AppKit
import MoneyJarCore
import MoneyJarUI
import SwiftUI

@MainActor
final class AppStore: VaultStore {
    @Published var section: Section = .overview
    @Published var month = Date()
    @Published var filter = TransactionFilter()
    @Published var composer: Composer?
    @Published var openJarID: UUID?
    @Published var openLoanID: UUID?
    /// Bumped when the pairing code changes, so the sheet redraws.
    @Published private(set) var offer: PairingOffer?
    @Published private(set) var link: PairingLink?
    @Published private(set) var justConnected: SyncPeer?
    /// When each iPhone last checked in. The vault only records syncs that changed something.
    @Published private(set) var lastSeen: [UUID: Date] = [:]
    let reminders: Reminders
    private var server: SyncServer!

    enum Section: String, CaseIterable, Identifiable {
        case overview = "Overview", transactions = "Transactions", jars = "Jars", emis = "EMIs", recurring = "Recurring", analytics = "Analytics"
        case accounts = "Accounts", sync = "iPhone", backup = "Backup", settings = "Settings"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .overview: "square.grid.2x2"
            case .transactions: "list.bullet.rectangle"
            case .jars: "shippingbox"
            case .emis: "calendar.badge.clock"
            case .recurring: "repeat"
            case .analytics: "chart.bar"
            case .accounts: "building.columns"
            case .sync: "iphone"
            case .backup: "lock.icloud"
            case .settings: "gearshape"
            }
        }
    }

    func showExpenses(category: UUID?) {
        filter = TransactionFilter(kind: .expense, category: category.map { .some($0) } ?? .none)
        section = .transactions
    }

    func openJar(_ id: UUID) {
        openJarID = id
        section = .jars
    }

    func openLoan(_ id: UUID) {
        openLoanID = id
        section = .emis
    }

    private var lastActivity = Date()

    override init(folder: URL? = nil) {
        // Checks run against a temporary folder and must not schedule anything.
        reminders = Reminders(active: folder == nil)
        super.init(folder: folder)
        server = SyncServer(macName: Host.current().localizedName ?? "Mac", preferredPort: folder == nil ? SyncServer.usualPort : 0, host: .init(
            state: { [unowned self] in contents.sync ?? SyncState() },
            snapshot: { [unowned self] in snapshot },
            connected: { [unowned self] peer in
                guard addPeer(peer) else { return false }
                justConnected = peer
                return true
            },
            merged: { [unowned self] merged, id in
                lastSeen[id] = Date()
                return saveSynced(merged, with: id)
            },
            checked: { [unowned self] id in lastSeen[id] = Date() },
            offerChanged: { [unowned self] in
                offer = server.offer
                link = server.link
            }))
    }

    // MARK: Locking

    override func didUnlock() {
        lastActivity = Date()
        reminders.schedule(for: data)
        if !peers.isEmpty { server.start() }
    }

    override func didLock() {
        server.stop()
        offer = nil
        link = nil
        justConnected = nil
        lastSeen = [:]
        composer = nil
        openJarID = nil
        openLoanID = nil
        filter = .init()
        month = Date()
    }

    override func didStartOver() { reminders.schedule(for: AppData()) }
    override func dataChanged(bySync: Bool) { reminders.schedule(for: data) }

    func noteActivity() { lastActivity = Date() }

    func lockIfIdle() {
        // Typing on the iPhone isn't activity here, so don't lock while a code is waiting to be scanned.
        if let offer, offer.isOpen() { noteActivity() }
        let stored = UserDefaults.standard.integer(forKey: "autoLockMinutes")
        let minutes = stored == 0 ? 5 : stored
        if Date().timeIntervalSince(lastActivity) >= Double(minutes) * 60 { lock() }
    }

    // MARK: iPhone

    func offerConnection(_ offer: PairingOffer, hidesEMIs: Bool = false) {
        var offer = offer
        offer.hidesEMIs = hidesEMIs
        justConnected = nil
        server.start()
        server.begin(offer)
    }

    func endConnectionOffer() {
        server.endOffer()
        justConnected = nil
        if peers.isEmpty { server.stop() }
    }

    func disconnect(_ peer: SyncPeer) {
        removePeer(peer.id)
        if peers.isEmpty { server.stop() }
    }

    // MARK: Backup

    func setBackupPassphrase(_ passphrase: String) async {
        do {
            let current = contents.backupKeys
            let keys = try await Task.detached {
                try current?.changingPassphrase(to: passphrase) ?? BackupKeys.generate(passphrase: passphrase)
            }.value
            var next = contents
            next.backupKeys = keys
            commit(next)
        } catch { alert = "Couldn't create the backup keys. \(error.localizedDescription)" }
    }

    /// Writes a backup, then reads it back and decrypts it to be sure it can be restored.
    func writeBackup(to url: URL) -> Bool {
        guard let keys = contents.backupKeys else { return false }
        do {
            let raw = try BackupFile.make(data, keys: keys)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try raw.write(to: url, options: .atomic)
            let check = try BackupFile.read(Data(contentsOf: url)).open(with: .recoveryKeyFile(keys.recoveryKeyFile))
            guard check.data == data else { throw BackupError.tampered }
            var next = contents
            next.lastBackup = Date()
            return commit(next)
        } catch {
            alert = "The backup wasn't saved. \(error.localizedDescription)"
            return false
        }
    }

    var canUndoRestore: Bool { session?.loadUndoCopy() != nil }

    func restore(_ data: AppData, keys: BackupKeys) -> Bool {
        do {
            try session?.saveUndoCopy(contents)
            return commitRestored(VaultContents(data: data, backupKeys: keys, lastBackup: contents.lastBackup))
        } catch {
            alert = "Nothing was restored. \(error.localizedDescription)"
            return false
        }
    }

    func undoRestore() {
        guard let old = session?.loadUndoCopy(), commitRestored(old) else { return }
        session?.removeUndoCopy()
    }

    /// With an iPhone connected, a restore counts as a change made now, so the iPhone follows it. Otherwise restored
    /// records count as old, so connecting an iPhone later doesn't overwrite newer edits on it.
    private func commitRestored(_ restored: VaultContents) -> Bool {
        var next = restored
        next.sync = contents.sync
        if peers.isEmpty { next.sync?.stamps = [:] }
        return commit(next, noteChanges: !peers.isEmpty)
    }
}
