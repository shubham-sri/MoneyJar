import CryptoKit
import Foundation
import Network

/// First message, readable by anyone. Says who is calling and offers a key used only for this connection.
struct ClientHello: Codable {
    /// Raised when records gain something an older app would drop. 2 added the accounting month, 3 recurring payments, 4 transfers between accounts,
    /// 5 the account a jar is kept in, 6 to 8 hiding EMIs on an iPhone, 9 opening balances.
    /// The Android app has its own copy, SyncClient.PROTOCOL. Raise both together.
    static let current = 9
    var version = ClientHello.current
    /// The one-time token from the QR code, or this device's ID once connected.
    let token: String?
    let device: UUID?
    let ephemeral: Data
}

struct ServerHello: Codable {
    enum Refusal: String, Codable { case unknownDevice, expiredCode, newerVersion }
    var ephemeral: Data?
    var refusal: Refusal?
}

/// Everything after the hellos, always encrypted.
enum SyncMessage: Codable {
    case pair(secret: String, device: UUID, name: String)
    case paired(mac: UUID, name: String, key: Data)
    case wrongSecret(triesLeft: Int)
    case check(digest: Data)
    case upToDate(hidden: HiddenEMIs)
    case sendYours
    case snapshot(SyncSnapshot)
    /// The merged data, and the EMIs the iPhone should keep off its screens.
    case answer(SyncSnapshot, hidden: HiddenEMIs)
    case failed(Problem)
    enum Problem: String, Codable { case wrongClock, notSaved }
}

/// Encrypts one connection. The keys come from three things: throwaway keys from both sides (so recorded traffic
/// stays unreadable later), the Mac's own key from the QR code (so the iPhone knows it's the right Mac), and the
/// shared key from connecting (so the Mac knows it's the right iPhone).
struct SecureChannel {
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    private init(material: Data, transcript: Data, isClient: Bool) {
        let salt = Data(SHA256.hash(data: transcript))
        func key(_ direction: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: material), salt: salt, info: Data("moneyjar.sync.v1.\(direction)".utf8), outputByteCount: 32)
        }
        sendKey = key(isClient ? "up" : "down")
        receiveKey = key(isClient ? "down" : "up")
    }

    static func client(ephemeral: Curve25519.KeyAgreement.PrivateKey, mac: Data, macEphemeral: Data, shared: Data?, transcript: Data) throws -> SecureChannel {
        let first = try ephemeral.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: macEphemeral))
        let second = try ephemeral.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: mac))
        return .init(material: first.data + second.data + (shared ?? Data()), transcript: transcript, isClient: true)
    }

    static func server(ephemeral: Curve25519.KeyAgreement.PrivateKey, identity: Curve25519.KeyAgreement.PrivateKey, clientEphemeral: Data,
                       shared: Data?, transcript: Data) throws -> SecureChannel {
        let theirs = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: clientEphemeral)
        let first = try ephemeral.sharedSecretFromKeyAgreement(with: theirs)
        let second = try identity.sharedSecretFromKeyAgreement(with: theirs)
        return .init(material: first.data + second.data + (shared ?? Data()), transcript: transcript, isClient: false)
    }

    /// Counting the messages means one can't be repeated, dropped or reordered.
    private static func nonce(_ count: UInt64) throws -> ChaChaPoly.Nonce {
        try .init(data: Data(count: 4) + withUnsafeBytes(of: count.littleEndian) { Data($0) })
    }

    mutating func seal(_ plain: Data) throws -> Data {
        let box = try ChaChaPoly.seal(plain, using: sendKey, nonce: Self.nonce(sent))
        sent += 1
        var sealed = Data(capacity: plain.count + 16)
        sealed.append(box.ciphertext)
        sealed.append(box.tag)
        return sealed
    }

    mutating func open(_ sealed: Data) throws -> Data {
        guard sealed.count >= 16 else { throw SyncError.insecure }
        do {
            let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(received), ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
            let plain = try ChaChaPoly.open(box, using: receiveKey)
            received += 1
            return plain
        } catch { throw SyncError.insecure }
    }
}

private extension SharedSecret {
    var data: Data { withUnsafeBytes { Data($0) } }
}

/// A TCP connection carrying whole messages, each with its length in front.
@MainActor
final class SyncConnection {
    static let helloLimit = 1024
    static let messageLimit = 64 * 1024 * 1024

    private let connection: NWConnection
    private var channel: SecureChannel?
    private var opening: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?

    init(_ connection: NWConnection) { self.connection = connection }

    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    func open(within seconds: Double) async throws {
        limit(to: seconds)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            opening = continuation
            connection.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch state {
                    case .ready: self.opened(nil)
                    case .failed, .cancelled, .waiting(.posix(.ECONNREFUSED)): self.opened(SyncError.notFound); self.connection.cancel()
                    // Other waits can still succeed, such as while iOS asks to allow the local network.
                    default: break
                    }
                }
            }
            connection.start(queue: .main)
        }
    }

    private func opened(_ error: Error?) {
        guard let continuation = opening else { return }
        opening = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    /// Drops the connection if the other side goes quiet.
    func limit(to seconds: Double) {
        timeout?.cancel()
        timeout = Task { [connection] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { connection.cancel() }
        }
    }

    func close() {
        timeout?.cancel()
        // Lets the last message leave first.
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }

    func secure(with channel: SecureChannel) { self.channel = channel }

    func sendFrame(_ body: Data) async throws {
        try await sendRaw(withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body)
    }

    func sendRaw(_ frame: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if error != nil { continuation.resume(throwing: SyncError.interrupted) } else { continuation.resume() }
            })
        }
    }

    func receiveFrame(limit: Int) async throws -> Data {
        let header = try await receive(4)
        let length = header.reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= limit else { throw SyncError.insecure }
        return try await receive(length)
    }

    private func receive(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
                if let data, data.count == count { continuation.resume(returning: data) } else { continuation.resume(throwing: SyncError.interrupted) }
            }
        }
    }

    func send(_ message: SyncMessage) async throws {
        guard channel != nil else { throw SyncError.insecure }
        let sealed = try channel!.seal(JSONEncoder().encode(message))
        guard sealed.count <= Self.messageLimit else { throw SyncError.interrupted }
        try await sendFrame(sealed)
    }

    func receive() async throws -> SyncMessage {
        guard channel != nil else { throw SyncError.insecure }
        let plain = try channel!.open(try await receiveFrame(limit: Self.messageLimit))
        guard let message = try? JSONDecoder().decode(SyncMessage.self, from: plain) else { throw SyncError.newerVersion }
        return message
    }
}
