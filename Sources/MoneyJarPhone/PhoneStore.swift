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
    private var syncAgain = false
    private var pendingSync: Task<Void, Never>?

    /// The iPhone connects to one Mac.
    var mac: SyncPeer? { peers.first }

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
                if let answer {
                    let changes = SyncSnapshot.changeCount(sent.data, answer.data)
                    // Something may have been added here while waiting; merging keeps it, and sends it next.
                    let result = snapshot.merged(with: answer)
                    guard saveSynced(result, with: mac.id) else { syncStatus = .failed("The changes weren't saved."); return }
                    if changes > 0 { received = changes }
                    if result.digest != answer.digest { syncAgain = true }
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
