import CryptoKit
import Foundation

/// Which EMIs an iPhone keeps off its screens. They still sync, so totals stay the same.
public struct HiddenEMIs: Codable, Equatable {
    /// Every EMI, including ones added later.
    public var all: Bool
    public var loans: Set<UUID>

    public init(all: Bool = false, loans: Set<UUID> = []) { self.all = all; self.loans = loans }

    public var isEmpty: Bool { !all && loans.isEmpty }
    public func hides(_ loan: UUID) -> Bool { all || loans.contains(loan) }
}

/// A device this one syncs with. Lives inside the encrypted vault.
public struct SyncPeer: Codable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    /// Random key both devices got when they were connected. Without it the other side is refused.
    let key: Data
    public var lastSync: Date?
    /// How the iPhone finds the Mac. Empty on the Mac, which only answers.
    var address: SyncAddress?
    /// On the Mac: this iPhone gets every EMI, but keeps these off its screens.
    private var hidesEMIs: Bool?
    private var hiddenLoans: Set<UUID>?

    public var hiddenEMIs: HiddenEMIs {
        get { HiddenEMIs(all: hidesEMIs == true, loans: hiddenLoans ?? []) }
        set { hidesEMIs = newValue.all ? true : nil; hiddenLoans = newValue.loans.isEmpty ? nil : newValue.loans }
    }

    init(id: UUID, name: String, key: Data, address: SyncAddress? = nil, hiddenEMIs: HiddenEMIs = .init()) {
        self.id = id
        self.name = name
        self.key = key
        self.address = address
        self.hiddenEMIs = hiddenEMIs
    }
}

public struct SyncAddress: Codable, Equatable {
    var publicKey: Data
    /// Bonjour name, which keeps working when the Mac's IP address changes.
    var service: String
    var hosts: [String]
    var port: UInt16
}

/// What syncing needs to remember. Kept in the vault, and left out of backups.
public struct SyncState: Codable, Equatable {
    public internal(set) var deviceID = UUID()
    /// Proves to the iPhone that it reached the Mac whose QR code it scanned.
    var identity = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
    public var stamps: [String: Stamp] = [:]
    public var peers: [SyncPeer] = []
    /// On an iPhone: the Mac's choice. Kept after disconnecting, so that doesn't show them.
    private var hidesEMIs: Bool?
    private var hiddenLoans: Set<UUID>?

    public var hiddenEMIs: HiddenEMIs {
        get { HiddenEMIs(all: hidesEMIs == true, loans: hiddenLoans ?? []) }
        set { hidesEMIs = newValue.all ? true : nil; hiddenLoans = newValue.loans.isEmpty ? nil : newValue.loans }
    }

    public init() {}

    var privateKey: Curve25519.KeyAgreement.PrivateKey {
        get throws { try .init(rawRepresentation: identity) }
    }

    public mutating func add(_ peer: SyncPeer) {
        var peer = peer
        // Connecting the same iPhone again must not reveal what was hidden from it.
        if let old = peers.first(where: { $0.id == peer.id })?.hiddenEMIs {
            peer.hiddenEMIs = HiddenEMIs(all: old.all || peer.hiddenEMIs.all, loans: old.loans.union(peer.hiddenEMIs.loans))
        }
        peers.removeAll { $0.id == peer.id }
        peers.append(peer)
    }
}

public enum SyncError: LocalizedError, Equatable {
    case badCode, expiredCode, wrongSecret(triesLeft: Int), notConnected, notFound, insecure, wrongClock, newerVersion, notSaved, interrupted

    public var errorDescription: String? {
        switch self {
        case .badCode: "This isn't a MoneyJar connection code."
        case .expiredCode: "This code has expired or was already used. Make a new one on your Mac."
        case .wrongSecret(let left): left == 1 ? "That didn't match. 1 try left." : "That didn't match. \(left) tries left."
        case .notConnected: "Your Mac no longer recognises this iPhone. Disconnect here, then scan a new code."
        case .notFound: "Couldn't reach your Mac. Open and unlock MoneyJar on it, and check that both devices are on the same Wi-Fi."
        case .insecure: "The connection couldn't be verified, so nothing was synced."
        case .wrongClock: "The clocks on the two devices are more than a day apart. Correct the date and time, then sync again."
        case .newerVersion: "The two devices have different versions of MoneyJar. Update both, then sync again."
        case .notSaved: "The other device couldn't save the changes. Try again."
        case .interrupted: "The connection was lost. Try again."
        }
    }
}

/// What the QR code says: where the Mac is and how to recognise it. It never holds the password or key.
public struct PairingLink: Equatable {
    public let macName: String
    let token: String
    let address: SyncAddress

    init(macName: String, token: String, address: SyncAddress) {
        self.macName = macName
        self.token = token
        self.address = address
    }

    public var text: String {
        var parts = URLComponents()
        parts.scheme = "moneyjar"
        parts.host = "pair"
        parts.queryItems = [
            .init(name: "v", value: "1"), .init(name: "k", value: address.publicKey.base64URL), .init(name: "t", value: token),
            .init(name: "s", value: address.service), .init(name: "h", value: address.hosts.joined(separator: ",")),
            .init(name: "p", value: String(address.port)), .init(name: "n", value: macName),
        ]
        return parts.string ?? ""
    }

    public init(_ text: String) throws {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "moneyjar", parts.host == "pair" else { throw SyncError.badCode }
        let values = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        guard values["v"] == "1" else { throw SyncError.newerVersion }
        guard let key = Data(base64URL: values["k"] ?? ""), key.count == 32, let token = values["t"], !token.isEmpty,
              let service = values["s"], !service.isEmpty, let port = UInt16(values["p"] ?? ""), port > 0 else { throw SyncError.badCode }
        macName = String((values["n"] ?? "Mac").prefix(60))
        self.token = token
        address = SyncAddress(publicKey: key, service: service, hosts: (values["h"] ?? "").split(separator: ",").prefix(6).map(String.init), port: port)
    }
}

/// One offer to connect an iPhone, made on the Mac. Works once, for five minutes and five tries.
public struct PairingOffer {
    public enum Method: Hashable { case password, key }

    public static let lifetime: TimeInterval = 300
    public static let minimumPassword = 8

    public let method: Method
    public let secret: String
    public let expires: Date
    let token: String
    public internal(set) var triesLeft = 5
    /// Hide EMIs from the iPhone that connects with this, from its first sync on.
    public var hidesEMIs = false

    public static func password(_ password: String, now: Date = Date()) -> PairingOffer? {
        password.count < minimumPassword ? nil : PairingOffer(method: .password, secret: password, now: now)
    }

    /// Twelve characters, without the ones that are easy to misread.
    public static func key(now: Date = Date()) -> PairingOffer {
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let characters = KeyDerivation.randomBytes(12).map { letters[Int($0) % letters.count] }
        let groups = stride(from: 0, to: 12, by: 4).map { String(characters[$0..<$0 + 4]) }
        return PairingOffer(method: .key, secret: groups.joined(separator: "-"), now: now)
    }

    private init(method: Method, secret: String, now: Date) {
        self.method = method
        self.secret = secret
        expires = now.addingTimeInterval(Self.lifetime)
        token = KeyDerivation.randomBytes(16).base64URL
    }

    public func isOpen(at now: Date = Date()) -> Bool { triesLeft > 0 && now < expires }

    /// Compares hashes, which takes the same time however much of the guess is right.
    func accepts(_ guess: String) -> Bool {
        func clean(_ text: String) -> SHA256Digest {
            let plain = method == .key ? String(text.uppercased().filter { $0.isLetter || $0.isNumber }) : text.precomposedStringWithCanonicalMapping
            return SHA256.hash(data: Data(plain.utf8))
        }
        return clean(guess) == clean(secret)
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        var plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while plain.count % 4 != 0 { plain += "=" }
        self.init(base64Encoded: plain)
    }
}
