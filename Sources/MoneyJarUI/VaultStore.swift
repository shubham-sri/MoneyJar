import LocalAuthentication
import MoneyJarCore
import SwiftUI

/// Locking, saving and change tracking, shared by the Mac and iPhone apps.
@MainActor
open class VaultStore: ObservableObject {
    public enum Phase { case setup, locked, unlocked }

    @Published public private(set) var phase: Phase
    @Published public private(set) var contents = VaultContents()
    @Published public private(set) var touchIDEnabled = false
    @Published public private(set) var limiter: AttemptLimiter
    @Published public var alert: String?
    /// Amounts are hidden after every unlock, until they're shown with Face ID, Touch ID or the PIN.
    @Published public private(set) var revealed = false {
        didSet {
            Money.hidden = !revealed
            hiding?.cancel()
            hiding = nil
            guard revealed else { return }
            hiding = Task { [weak self, showsFor] in
                try? await Task.sleep(for: showsFor)
                if !Task.isCancelled { self?.hide() }
            }
        }
    }
    /// How long amounts stay visible before they hide themselves.
    public var showsFor: Duration = .seconds(300)
    private var hiding: Task<Void, Never>?
    @Published public var askingPIN = false
    /// Why the PIN is being asked for, if Face ID or Touch ID failed.
    @Published public private(set) var revealProblem: String?
    private var revealing = false

    public private(set) var session: VaultSession?
    private let folder: URL
    private var vaultURL: URL { folder.appendingPathComponent("data.vault") }
    private var limiterURL: URL { folder.appendingPathComponent("attempts.json") }

    public var data: AppData { contents.data }

    public init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MoneyJar")
        self.folder = base
        Money.hidden = true
        limiter = .load(base.appendingPathComponent("attempts.json"))
        phase = FileManager.default.fileExists(atPath: base.appendingPathComponent("data.vault").path) ? .locked : .setup
    }

    // MARK: For the apps to extend

    open func didUnlock() {}
    open func didLock() {}
    open func didStartOver() {}
    open func dataChanged(bySync: Bool) {}

    // MARK: Locking

    public static var touchIDAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// "Face ID" or "Touch ID", whichever this device has.
    public static let biometryName: String = {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType == .faceID ? "Face ID" : "Touch ID"
    }()

    public var canUnlockWithTouchID: Bool { Self.touchIDAvailable && VaultSession.hasTouchID(at: vaultURL) }

    public func setUp(pin: String, touchID: Bool) async {
        let url = vaultURL
        do {
            var fresh = VaultContents()
            fresh.sync = SyncState()
            let session = try await Task.detached { [fresh] in try VaultSession.create(at: url, pin: pin, contents: fresh) }.value
            adopt(session, fresh)
            // Nothing to hide yet.
            revealed = true
            if touchID { setTouchID(true) }
        } catch { alert = "Couldn't create your data file. \(error.localizedDescription)" }
    }

    /// Returns a message to show when the PIN is refused.
    public func unlock(pin: String) async -> String? {
        guard limiter.secondsLeft() == 0 else { return nil }
        let url = vaultURL
        do {
            let (session, contents) = try await Task.detached { try VaultSession.open(at: url, pin: pin) }.value
            limiter.reset()
            limiter.save(limiterURL)
            adopt(session, contents)
            return nil
        } catch VaultError.wrongPIN {
            limiter.recordFailure()
            limiter.save(limiterURL)
            return VaultError.wrongPIN.localizedDescription
        } catch { return error.localizedDescription }
    }

    public func unlockWithTouchID() async -> String? {
        let url = vaultURL
        let context = LAContext()
        context.localizedReason = "unlock your savings"
        context.localizedFallbackTitle = ""
        do {
            let (session, contents) = try await Task.detached {
                try VaultSession.openWithTouchID(at: url, context: context)
            }.value
            limiter.reset()
            limiter.save(limiterURL)
            adopt(session, contents)
            return nil
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            return nil
        } catch {
            let name = Self.biometryName, what = name == "Face ID" ? "Face ID was set up again" : "your fingerprints changed"
            return "\(name) didn't work. Use your PIN. If \(what), turn \(name) on again in Settings."
        }
    }

    public func lock() {
        guard phase == .unlocked else { return }
        session = nil
        contents = VaultContents(data: AppData())
        alert = nil
        hide()
        askingPIN = false
        phase = .locked
        didLock()
    }

    // MARK: Hiding amounts on screen

    public func hide() {
        revealed = false
        revealProblem = nil
    }

    /// Asks for Face ID or Touch ID, or for the PIN if neither is on or it didn't work.
    /// A form passes `needPIN` to show the PIN question itself, as it covers the page.
    public func reveal(needPIN: (() -> Void)? = nil) {
        guard phase == .unlocked, !revealed, !revealing else { return }
        revealProblem = nil
        let askPIN = needPIN ?? { self.askingPIN = true }
        guard canUnlockWithTouchID else { askPIN(); return }
        revealing = true
        let url = vaultURL, asked = session
        let context = LAContext()
        context.localizedReason = "show your amounts"
        context.localizedFallbackTitle = ""
        Task {
            defer { revealing = false }
            do {
                // Opening the vault again means only the chip's own check counts, with the faces or fingerprints enrolled when it was turned on.
                _ = try await Task.detached { try VaultSession.openWithTouchID(at: url, context: context) }.value
                finishReveal(asked)
            } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            } catch {
                guard phase == .unlocked, session === asked else { return }
                revealProblem = "\(Self.biometryName) didn't work. Use your PIN."
                askPIN()
            }
        }
    }

    /// Returns a message if the PIN is refused. Wrong tries count towards the same limit as on the lock screen.
    public func reveal(pin: String) async -> String? {
        guard phase == .unlocked, limiter.secondsLeft() == 0 else { return nil }
        let url = vaultURL, asked = session
        do {
            _ = try await Task.detached { try VaultSession.open(at: url, pin: pin) }.value
            limiter.reset()
            limiter.save(limiterURL)
            finishReveal(asked)
            return nil
        } catch VaultError.wrongPIN {
            limiter.recordFailure()
            limiter.save(limiterURL)
            return VaultError.wrongPIN.localizedDescription
        } catch { return error.localizedDescription }
    }

    /// It may have been locked while the question was on screen.
    private func finishReveal(_ asked: VaultSession?) {
        guard phase == .unlocked, session === asked else { return }
        revealProblem = nil
        revealed = true
    }

    private func adopt(_ session: VaultSession, _ contents: VaultContents) {
        self.session = session
        self.contents = contents
        touchIDEnabled = session.touchIDEnabled
        // Data from before 1.4: give this device its sync identity once, so it never changes.
        if contents.sync == nil {
            var next = contents
            next.sync = SyncState()
            commit(next)
        }
        phase = .unlocked
        didUnlock()
    }

    /// Sets the locked data aside (never deletes it) so a new PIN can be created.
    public func startOver() {
        do {
            let aside = folder.appendingPathComponent("data-set-aside-\(Int(Date().timeIntervalSince1970)).vault")
            try FileManager.default.moveItem(at: vaultURL, to: aside)
            limiter.reset()
            limiter.save(limiterURL)
            phase = .setup
            didStartOver()
        } catch { alert = "Couldn't start over. \(error.localizedDescription)" }
    }

    // MARK: Data

    /// Every change is written to disk straight away. If that fails, the change is dropped and the user is told.
    @discardableResult
    public func update(_ change: (inout AppData) -> Void) -> Bool {
        var next = contents
        change(&next.data)
        return commit(next)
    }

    /// `noteChanges` stamps what changed, so syncing knows which version is newer.
    @discardableResult
    public func commit(_ next: VaultContents, noteChanges: Bool = true, bySync: Bool = false) -> Bool {
        guard let session else { return false }
        var next = next
        let changed = contents.data != next.data
        if changed && noteChanges {
            var sync = next.sync ?? SyncState()
            var snapshot = SyncSnapshot(data: contents.data, stamps: sync.stamps)
            snapshot.apply(next.data)
            sync.stamps = snapshot.stamps
            next.sync = sync
        }
        do {
            try session.save(next)
            contents = next
            if changed { dataChanged(bySync: bySync) }
            return true
        } catch {
            alert = "That change wasn't saved. \(error.localizedDescription)"
            return false
        }
    }

    // MARK: Syncing

    public var peers: [SyncPeer] { contents.sync?.peers ?? [] }
    public var snapshot: SyncSnapshot { SyncSnapshot(data: contents.data, stamps: contents.sync?.stamps ?? [:]) }

    public func addPeer(_ peer: SyncPeer) -> Bool {
        var next = contents
        next.sync = next.sync ?? SyncState()
        next.sync?.add(peer)
        return commit(next)
    }

    public func removePeer(_ id: UUID) {
        var next = contents
        next.sync?.peers.removeAll { $0.id == id }
        commit(next)
    }

    public func setHiddenEMIs(_ hidden: HiddenEMIs, for id: UUID) {
        guard let i = peers.firstIndex(where: { $0.id == id }), peers[i].hiddenEMIs != hidden else { return }
        var next = contents
        next.sync?.peers[i].hiddenEMIs = hidden
        commit(next)
    }

    /// The EMIs the Mac asked this iPhone to keep off its screens.
    public var hiddenEMIs: HiddenEMIs { contents.sync?.hiddenEMIs ?? .init() }

    public func setHiddenEMIsHere(_ hidden: HiddenEMIs) {
        guard hiddenEMIs != hidden else { return }
        var next = contents
        next.sync?.hiddenEMIs = hidden
        commit(next)
    }

    /// Saves merged data, which already carries its own stamps.
    public func saveSynced(_ merged: SyncSnapshot, with peer: UUID) -> Bool {
        var next = contents
        next.data = merged.data
        next.sync?.stamps = merged.stamps
        if let i = next.sync?.peers.firstIndex(where: { $0.id == peer }) { next.sync?.peers[i].lastSync = Date() }
        return commit(next, noteChanges: false, bySync: true)
    }

    // MARK: Security settings

    public func changePIN(from old: String, to new: String) -> String? {
        do { try session?.changePIN(from: old, to: new); return nil } catch { return error.localizedDescription }
    }

    public func setTouchID(_ on: Bool) {
        do {
            if on { try session?.enableTouchID() } else { try session?.disableTouchID() }
        } catch { alert = "Couldn't change \(Self.biometryName). \(error.localizedDescription)" }
        touchIDEnabled = session?.touchIDEnabled ?? false
    }
}
