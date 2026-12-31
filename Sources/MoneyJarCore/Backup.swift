import CryptoKit
import Foundation

public enum BackupError: LocalizedError {
    case notABackup, wrongPassphrase, wrongKey, tampered, badKeyFile, newerVersion

    public var errorDescription: String? {
        switch self {
        case .notABackup: "This isn't a MoneyJar backup file."
        case .wrongPassphrase: "That passphrase doesn't open this backup."
        case .wrongKey: "This recovery key belongs to a different backup."
        case .tampered: "This backup is damaged or has been changed, so it wasn't restored."
        case .badKeyFile: "This isn't a MoneyJar recovery key file."
        case .newerVersion: "This backup was made by a newer version of MoneyJar."
        }
    }
}

/// The public/private key pair that protects backups. Lives inside the encrypted vault.
/// `lockedPrivateKey` is the private key encrypted with the backup passphrase; only that form goes in a backup.
public struct BackupKeys: Codable, Equatable {
    struct LockedKey: Codable, Equatable {
        var salt: Data
        var iterations: Int
        var box: Data
    }

    let privateKey: Data
    let lockedPrivateKey: LockedKey

    private var key: Curve25519.KeyAgreement.PrivateKey {
        get throws { try .init(rawRepresentation: privateKey) }
    }

    public static func generate(passphrase: String) throws -> BackupKeys {
        try lock(Curve25519.KeyAgreement.PrivateKey().rawRepresentation, passphrase: passphrase)
    }

    /// Same key pair, new passphrase.
    public func changingPassphrase(to passphrase: String) throws -> BackupKeys {
        try Self.lock(privateKey, passphrase: passphrase)
    }

    private static func lock(_ raw: Data, passphrase: String) throws -> BackupKeys {
        let publicKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw).publicKey.rawRepresentation
        let salt = KeyDerivation.randomBytes(16)
        let wrapping = SymmetricKey(data: KeyDerivation.stretch(passphrase, salt: salt, iterations: KeyDerivation.iterations))
        let box = try AES.GCM.seal(raw, using: wrapping, authenticating: publicKey).combined!
        return .init(privateKey: raw, lockedPrivateKey: .init(salt: salt, iterations: KeyDerivation.iterations, box: box))
    }

    // MARK: Recovery key file

    private static let keyPrefix = "MONEYJAR-KEY-1:"

    public var recoveryKeyFile: Data {
        Data("""
        MoneyJar recovery key
        Anyone with this file can open your MoneyJar backups.
        Keep it offline (a USB stick or a printout), not in Google Drive.

        \(Self.keyPrefix)\(privateKey.base64EncodedString())

        """.utf8)
    }

    static func privateKey(fromRecoveryFile file: Data) throws -> Data {
        guard let line = String(data: file, encoding: .utf8)?.split(whereSeparator: \.isNewline)
            .first(where: { $0.hasPrefix(keyPrefix) }),
            let raw = Data(base64Encoded: line.dropFirst(keyPrefix.count).trimmingCharacters(in: .whitespaces)),
            raw.count == 32 else { throw BackupError.badKeyFile }
        return raw
    }

    fileprivate func seal(_ plain: Data, info: Data) throws -> (encapsulated: Data, ciphertext: Data) {
        let key = try key
        // Authenticated with our own private key: someone who can edit the Drive file
        // knows the public key, but still can't forge a backup we would accept.
        var sender = try HPKE.Sender(recipientKey: key.publicKey, ciphersuite: .Curve25519_SHA256_ChachaPoly,
                                     info: info, authenticatedBy: key)
        return (sender.encapsulatedKey, try sender.seal(plain))
    }
}

public struct BackupFile: Codable {
    public static let fileExtension = "jarbackup"

    var format = "moneyjar-backup"
    var version = 1
    public let createdAt: Date
    let publicKey: Data
    let lockedPrivateKey: BackupKeys.LockedKey
    let encapsulatedKey: Data
    let ciphertext: Data

    public enum Secret {
        case passphrase(String)
        case recoveryKeyFile(Data)
    }

    private static func info(createdAt: Date, publicKey: Data) -> Data {
        Data("moneyjar-backup|1|\(Int(createdAt.timeIntervalSince1970))|".utf8) + publicKey
    }

    public static func make(_ data: AppData, keys: BackupKeys, now: Date = Date()) throws -> Data {
        let created = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        let publicKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: keys.privateKey).publicKey.rawRepresentation
        let sealed = try keys.seal(JSONEncoder().encode(data), info: info(createdAt: created, publicKey: publicKey))
        let file = BackupFile(createdAt: created, publicKey: publicKey, lockedPrivateKey: keys.lockedPrivateKey,
                              encapsulatedKey: sealed.encapsulated, ciphertext: sealed.ciphertext)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(file)
    }

    public static func read(_ raw: Data) throws -> BackupFile {
        struct Header: Decodable { let format: String; let version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: raw), header.format == "moneyjar-backup"
        else { throw BackupError.notABackup }
        guard header.version == 1 else { throw BackupError.newerVersion }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(BackupFile.self, from: raw) else { throw BackupError.tampered }
        return file
    }

    /// Decrypts, and returns the key pair too so later backups keep using it.
    public func open(with secret: Secret) throws -> (data: AppData, keys: BackupKeys) {
        let raw: Data
        switch secret {
        case .passphrase(let passphrase):
            guard (100_000...10_000_000).contains(lockedPrivateKey.iterations) else { throw BackupError.tampered }
            let wrapping = SymmetricKey(data: KeyDerivation.stretch(
                passphrase, salt: lockedPrivateKey.salt, iterations: lockedPrivateKey.iterations))
            guard let opened = try? AES.GCM.open(.init(combined: lockedPrivateKey.box), using: wrapping, authenticating: publicKey)
            else { throw BackupError.wrongPassphrase }
            raw = opened
        case .recoveryKeyFile(let file):
            raw = try BackupKeys.privateKey(fromRecoveryFile: file)
        }
        guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw),
              key.publicKey.rawRepresentation == publicKey else { throw BackupError.wrongKey }
        do {
            var recipient = try HPKE.Recipient(
                privateKey: key, ciphersuite: .Curve25519_SHA256_ChachaPoly,
                info: Self.info(createdAt: createdAt, publicKey: publicKey),
                encapsulatedKey: encapsulatedKey, authenticatedBy: key.publicKey)
            let data = try JSONDecoder().decode(AppData.self, from: recipient.open(ciphertext))
            return (data, BackupKeys(privateKey: raw, lockedPrivateKey: lockedPrivateKey))
        } catch { throw BackupError.tampered }
    }
}

#if os(macOS)
/// Finds Google Drive's synced folders. Google Drive for Desktop does the uploading, so no API keys are needed.
public enum DriveFolder {
    public static func detect(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let fm = FileManager.default
        let cloud = home.appendingPathComponent("Library/CloudStorage")
        let accounts = (try? fm.contentsOfDirectory(at: cloud, includingPropertiesForKeys: nil)) ?? []
        return accounts.filter { $0.lastPathComponent.hasPrefix("GoogleDrive-") }
            .map { $0.appendingPathComponent("My Drive") }
            .filter { fm.fileExists(atPath: $0.path) }
            .sorted { $0.path < $1.path }
    }

    public static func backups(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == BackupFile.fileExtension }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    public static func fileName(for date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "MoneyJar \(f.string(from: date)).\(BackupFile.fileExtension)"
    }
}
#endif
