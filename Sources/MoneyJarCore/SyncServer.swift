import CryptoKit
import Foundation
import Network

/// The Mac's side. Runs only while MoneyJar is unlocked, and accepts connections only from the local network.
@MainActor
public final class SyncServer {
    /// What the server needs from the app. All of it comes from the unlocked vault.
    public struct Host {
        public var state: () -> SyncState
        public var snapshot: () -> SyncSnapshot
        /// Saves a newly connected device. False if it couldn't be saved.
        public var connected: (SyncPeer) -> Bool
        /// Saves the merged data. False if it couldn't be saved.
        public var merged: (SyncSnapshot, UUID) -> Bool
        /// The two sides already matched.
        public var checked: (UUID) -> Void
        public var offerChanged: () -> Void

        public init(state: @escaping () -> SyncState, snapshot: @escaping () -> SyncSnapshot, connected: @escaping (SyncPeer) -> Bool,
                    merged: @escaping (SyncSnapshot, UUID) -> Bool, checked: @escaping (UUID) -> Void, offerChanged: @escaping () -> Void) {
            self.state = state
            self.snapshot = snapshot
            self.connected = connected
            self.merged = merged
            self.checked = checked
            self.offerChanged = offerChanged
        }
    }

    nonisolated static let serviceType = "_moneyjar._tcp"
    /// Always the same if it's free, so the iPhone can still find the Mac where Bonjour is blocked.
    public nonisolated static let usualPort: UInt16 = 51_827

    private let host: Host
    private let macName: String
    private let preferredPort: UInt16
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: SyncConnection] = [:]
    public private(set) var offer: PairingOffer?
    public private(set) var port: UInt16?
    private var stopped = true

    public init(macName: String, preferredPort: UInt16 = SyncServer.usualPort, host: Host) {
        self.macName = macName
        self.preferredPort = preferredPort
        self.host = host
    }

    private var serviceName: String { "MoneyJar-\(host.state().deviceID.uuidString.prefix(8))" }

    public func start() {
        guard stopped else { return }
        stopped = false
        listen(on: NWEndpoint.Port(rawValue: preferredPort) ?? .any)
    }

    public func stop() {
        stopped = true
        offer = nil
        port = nil
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.close() }
        connections = [:]
    }

    private func listen(on wanted: NWEndpoint.Port) {
        let parameters = SyncConnection.parameters
        parameters.acceptLocalOnly = true
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: wanted) else {
            if wanted != .any { listen(on: .any) }
            return
        }
        self.listener = listener
        listener.service = .init(name: serviceName, type: Self.serviceType)
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listener === listener, !self.stopped else { return }
                switch state {
                case .ready:
                    self.port = listener.port?.rawValue
                    self.host.offerChanged()
                case .failed:
                    // Most likely another program has the port.
                    listener.cancel()
                    self.port = nil
                    if wanted != .any { self.listen(on: .any) } else { self.host.offerChanged() }
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.start(queue: .main)
    }

    // MARK: Connecting a new iPhone

    public func begin(_ offer: PairingOffer) { self.offer = offer; host.offerChanged() }
    public func endOffer() { offer = nil; host.offerChanged() }

    /// nil until the network side is ready.
    public var link: PairingLink? {
        guard let offer, let port, let key = try? host.state().privateKey.publicKey.rawRepresentation else { return nil }
        return PairingLink(macName: macName, token: offer.token,
                           address: SyncAddress(publicKey: key, service: serviceName, hosts: LocalNetwork.addresses(), port: port))
    }

    // MARK: Answering

    private func accept(_ raw: NWConnection) {
        guard !stopped, connections.count < 8 else { raw.cancel(); return }
        let connection = SyncConnection(raw)
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        Task {
            try? await answer(connection)
            connection.close()
            connections[id] = nil
        }
    }

    private func answer(_ connection: SyncConnection) async throws {
        try await connection.open(within: 10)
        let helloData = try await connection.receiveFrame(limit: SyncConnection.helloLimit)
        guard let hello = try? JSONDecoder().decode(ClientHello.self, from: helloData) else { return }
        func refuse(_ why: ServerHello.Refusal) async throws { try await connection.sendFrame(JSONEncoder().encode(ServerHello(refusal: why))) }
        guard hello.version == ClientHello.current else { return try await refuse(.newerVersion) }

        var peer: SyncPeer?
        if let token = hello.token {
            guard let offer, offer.isOpen(), offer.token == token else { return try await refuse(.expiredCode) }
        } else {
            peer = host.state().peers.first { $0.id == hello.device }
            guard peer != nil else { return try await refuse(.unknownDevice) }
        }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let replyData = try JSONEncoder().encode(ServerHello(ephemeral: ephemeral.publicKey.rawRepresentation))
        let channel = try SecureChannel.server(ephemeral: ephemeral, identity: host.state().privateKey, clientEphemeral: hello.ephemeral,
                                               shared: peer?.key, transcript: helloData + replyData)
        try await connection.sendFrame(replyData)
        connection.secure(with: channel)
        // Fails here if the caller doesn't hold the shared key.
        let message = try await connection.receive()
        guard !stopped else { return }
        switch (message, peer) {
        case let (.pair(secret, device, name), nil): try await pair(connection, token: hello.token, secret: secret, device: device, name: name)
        case let (.check(digest), peer?): try await sync(connection, digest: digest, peer: peer)
        default: throw SyncError.insecure
        }
    }

    private func pair(_ connection: SyncConnection, token: String?, secret: String, device: UUID, name: String) async throws {
        guard var offer, offer.isOpen(), offer.token == token else { return try await connection.send(.wrongSecret(triesLeft: 0)) }
        guard offer.accepts(secret) else {
            offer.triesLeft -= 1
            self.offer = offer
            host.offerChanged()
            return try await connection.send(.wrongSecret(triesLeft: offer.triesLeft))
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)
        let peer = SyncPeer(id: device, name: cleanName.isEmpty ? "iPhone" : String(cleanName), key: KeyDerivation.randomBytes(32),
                            hiddenEMIs: .init(all: offer.hidesEMIs))
        guard host.connected(peer) else { return try await connection.send(.failed(.notSaved)) }
        // Used once.
        endOffer()
        try await connection.send(.paired(mac: host.state().deviceID, name: macName, key: peer.key))
    }

    private func sync(_ connection: SyncConnection, digest: Data, peer: SyncPeer) async throws {
        // Read each time, as the choice can change while the data is on its way.
        var hidden: HiddenEMIs { host.state().peers.first { $0.id == peer.id }?.hiddenEMIs ?? .init() }
        if digest == host.snapshot().digest {
            host.checked(peer.id)
            return try await connection.send(.upToDate(hidden: hidden))
        }
        connection.limit(to: 60)
        try await connection.send(.sendYours)
        guard case .snapshot(let theirs) = try await connection.receive() else { throw SyncError.insecure }
        // The app may have been locked, or the iPhone removed, while the data was on its way.
        guard !stopped, host.state().peers.contains(where: { $0.id == peer.id }) else { throw SyncError.interrupted }
        guard theirs.hasPlausibleTimes() else { return try await connection.send(.failed(.wrongClock)) }
        let merged = host.snapshot().merged(with: theirs)
        guard host.merged(merged, peer.id) else { return try await connection.send(.failed(.notSaved)) }
        try await connection.send(.answer(merged, hidden: hidden))
    }
}

enum LocalNetwork {
    /// This device's IPv4 addresses on Wi-Fi and Ethernet.
    static func addresses() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var found: [String] = []
        for item in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let entry = item?.pointee, let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP) != 0, String(cString: entry.ifa_name).hasPrefix("en") else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found.append(String(cString: name))
        }
        return found
    }
}
