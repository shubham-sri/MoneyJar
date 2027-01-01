import CryptoKit
import Foundation
import Network

/// What came back from the Mac.
public struct SyncAnswer {
    /// nil when both already match.
    public let snapshot: SyncSnapshot?
    /// What this iPhone should keep off its screens.
    public let hidden: HiddenEMIs
}

/// The iPhone's side. It always makes the call; the Mac answers.
@MainActor
public enum SyncClient {
    /// Connects to a new Mac with the password or key chosen there.
    public static func pair(_ link: PairingLink, secret: String, device: UUID, deviceName: String) async throws -> SyncPeer {
        let connection = try await call(link.address, token: link.token, device: nil, shared: nil)
        defer { connection.close() }
        try await connection.send(.pair(secret: secret, device: device, name: deviceName))
        switch try await connection.receive() {
        case let .paired(mac, name, key):
            guard key.count == 32 else { throw SyncError.insecure }
            return SyncPeer(id: mac, name: name, key: key, address: link.address)
        case .wrongSecret(let left): throw left > 0 ? SyncError.wrongSecret(triesLeft: left) : SyncError.expiredCode
        case .failed: throw SyncError.notSaved
        default: throw SyncError.insecure
        }
    }

    /// Swaps changes with the Mac. Merged data must be merged once more, in case something changed here while waiting.
    public static func sync(_ mine: SyncSnapshot, with peer: SyncPeer, device: UUID) async throws -> SyncAnswer {
        guard let address = peer.address else { throw SyncError.notConnected }
        let connection = try await call(address, token: nil, device: device, shared: peer.key)
        defer { connection.close() }
        try await connection.send(.check(digest: mine.digest))
        switch try await connection.receive() {
        case .upToDate(let hidden): return SyncAnswer(snapshot: nil, hidden: hidden)
        case .sendYours: break
        default: throw SyncError.insecure
        }
        connection.limit(to: 60)
        try await connection.send(.snapshot(mine))
        switch try await connection.receive() {
        case let .answer(merged, hidden):
            guard merged.hasPlausibleTimes() else { throw SyncError.wrongClock }
            return SyncAnswer(snapshot: merged, hidden: hidden)
        case .failed(.wrongClock): throw SyncError.wrongClock
        case .failed(.notSaved): throw SyncError.notSaved
        default: throw SyncError.insecure
        }
    }

    private static func call(_ address: SyncAddress, token: String?, device: UUID?, shared: Data?) async throws -> SyncConnection {
        let connection = try await connect(address)
        do {
            let ephemeral = Curve25519.KeyAgreement.PrivateKey()
            let hello = try JSONEncoder().encode(ClientHello(token: token, device: device, ephemeral: ephemeral.publicKey.rawRepresentation))
            try await connection.sendFrame(hello)
            let replyData = try await connection.receiveFrame(limit: SyncConnection.helloLimit)
            guard let reply = try? JSONDecoder().decode(ServerHello.self, from: replyData) else { throw SyncError.insecure }
            switch reply.refusal {
            case .unknownDevice: throw SyncError.notConnected
            case .expiredCode: throw SyncError.expiredCode
            case .newerVersion: throw SyncError.newerVersion
            case nil: break
            }
            guard let macEphemeral = reply.ephemeral else { throw SyncError.insecure }
            connection.secure(with: try SecureChannel.client(ephemeral: ephemeral, mac: address.publicKey, macEphemeral: macEphemeral,
                                                             shared: shared, transcript: hello + replyData))
            return connection
        } catch {
            connection.close()
            throw error
        }
    }

    /// Tries the Mac's last known addresses, then looks for it by name.
    private static func connect(_ address: SyncAddress) async throws -> SyncConnection {
        guard let port = NWEndpoint.Port(rawValue: address.port) else { throw SyncError.badCode }
        var places = address.hosts.map { NWEndpoint.hostPort(host: .init($0), port: port) }
        places.append(.service(name: address.service, type: SyncServer.serviceType, domain: "local.", interface: nil))
        for (index, place) in places.enumerated() {
            let connection = SyncConnection(NWConnection(to: place, using: SyncConnection.parameters))
            do {
                try await connection.open(within: index == places.count - 1 ? 10 : 2)
                connection.limit(to: 15)
                return connection
            } catch { connection.close() }
        }
        throw SyncError.notFound
    }
}
