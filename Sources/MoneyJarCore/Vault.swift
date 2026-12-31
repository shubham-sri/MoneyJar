import CryptoKit
import Foundation
import LocalAuthentication

public enum VaultError: LocalizedError {
    case wrongPIN, damaged, touchIDOff, unsupported

    public var errorDescription: String? {
        switch self {
        case .wrongPIN: "That PIN didn't match."
        case .damaged: "The data file can't be read. It may be damaged, or it was made on another device."
        case .touchIDOff: "Touch ID or Face ID isn't set up for MoneyJar."
        case .unsupported: "This data was saved by a newer version of MoneyJar."
        }
    }
}

public struct VaultContents: Codable, Equatable {
    public var data: AppData
    public var backupKeys: BackupKeys?
    public var lastBackup: Date?
    /// Added in 1.4. Missing until something is changed or a device is connected.
    public var sync: SyncState?

    public init(data: AppData = .starter(), backupKeys: BackupKeys? = nil, lastBackup: Date? = nil) {
        self.data = data
        self.backupKeys = backupKeys
        self.lastBackup = lastBackup
    }
}

/// What is on disk. Everything personal is inside `payload`, encrypted with a random data key.
/// The data key itself is stored only in wrapped form, once for the PIN and once for Touch ID.
struct VaultFile: Codable {
    struct PINLock: Codable {
        var salt: Data
        var iterations: Int
        /// Secure Enclave key (an opaque blob only this Mac's chip can use). Ties PIN guessing to this Mac.
        var deviceKey: Data?
        var ephemeralPublicKey: Data?
        var wrappedKey: Data
    }
    struct TouchLock: Codable {
        /// Secure Enclave key the chip will only use after a fingerprint match.
        var deviceKey: Data
        var ephemeralPublicKey: Data
        var wrappedKey: Data
    }
    var version = 1
    var pin: PINLock
    var touch: TouchLock?
    var payload: Data
}

/// An unlocked vault. Dropping it drops the data key.
public final class VaultSession {
    private let url: URL
    private let key: SymmetricKey
    private var file: VaultFile
    private static let payloadTag = Data("moneyjar.vault.v1".utf8)

    private init(url: URL, key: SymmetricKey, file: VaultFile) {
        self.url = url
        self.key = key
        self.file = file
    }

    // MARK: Creating and opening

    public static func create(at url: URL, pin: String, contents: VaultContents,
                              useSecureEnclave: Bool = SecureEnclave.isAvailable) throws -> VaultSession {
        let key = SymmetricKey(size: .bits256)
        let file = VaultFile(pin: try lock(key, pin: pin, useSecureEnclave: useSecureEnclave),
                             touch: nil, payload: try seal(contents, with: key))
        let session = VaultSession(url: url, key: key, file: file)
        try session.write()
        return session
    }

    public static func open(at url: URL, pin: String) throws -> (VaultSession, VaultContents) {
        let file = try load(url)
        return try finish(url, file, key: unlock(file.pin, pin: pin))
    }

    /// Shows the system Touch ID prompt. Blocks until the user responds, so call it off the main thread.
    public static func openWithTouchID(at url: URL, context: LAContext) throws -> (VaultSession, VaultContents) {
        let file = try load(url)
        guard let touch = file.touch else { throw VaultError.touchIDOff }
        let deviceKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(
            dataRepresentation: touch.deviceKey, authenticationContext: context)
        let shared = try deviceKey.sharedSecretFromKeyAgreement(
            with: .init(x963Representation: touch.ephemeralPublicKey))
        let wrappingKey = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: touch.ephemeralPublicKey, sharedInfo: Data("moneyjar.touch".utf8), outputByteCount: 32)
        guard let raw = try? AES.GCM.open(.init(combined: touch.wrappedKey), using: wrappingKey) else { throw VaultError.damaged }
        return try finish(url, file, key: SymmetricKey(data: raw))
    }

    public static func hasTouchID(at url: URL) -> Bool { (try? load(url))?.touch != nil }

    // MARK: Using

    public var touchIDEnabled: Bool { file.touch != nil }

    public func save(_ contents: VaultContents) throws {
        try commit { $0.payload = try Self.seal(contents, with: key) }
    }

    public func changePIN(from current: String, to new: String) throws {
        _ = try Self.unlock(file.pin, pin: current)
        try commit { $0.pin = try Self.lock(key, pin: new, useSecureEnclave: SecureEnclave.isAvailable) }
    }

    public func enableTouchID() throws {
        var error: Unmanaged<CFError>?
        // biometryCurrentSet: adding or removing a fingerprint in System Settings turns this key off.
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error)
        else { throw error!.takeRetainedValue() as Error }
        let deviceKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let ephemeralPublic = ephemeral.publicKey.x963Representation
        let wrappingKey = try ephemeral.sharedSecretFromKeyAgreement(with: deviceKey.publicKey)
            .hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeralPublic,
                                     sharedInfo: Data("moneyjar.touch".utf8), outputByteCount: 32)
        let wrapped = try AES.GCM.seal(key.data, using: wrappingKey).combined!
        try commit {
            $0.touch = .init(deviceKey: deviceKey.dataRepresentation, ephemeralPublicKey: ephemeralPublic, wrappedKey: wrapped)
        }
    }

    public func disableTouchID() throws { try commit { $0.touch = nil } }

    /// Encrypted copy kept beside the vault so a restore can be undone.
    public func saveUndoCopy(_ contents: VaultContents) throws {
        try Self.writeSecurely(Self.seal(contents, with: key), to: undoURL)
    }

    public func loadUndoCopy() -> VaultContents? {
        guard let sealed = try? Data(contentsOf: undoURL) else { return nil }
        return try? Self.unseal(sealed, with: key)
    }

    public func removeUndoCopy() { try? FileManager.default.removeItem(at: undoURL) }

    // MARK: Internals

    private var undoURL: URL { url.deletingLastPathComponent().appendingPathComponent("before-restore.vault") }

    private static func finish(_ url: URL, _ file: VaultFile, key: SymmetricKey) throws -> (VaultSession, VaultContents) {
        (VaultSession(url: url, key: key, file: file), try unseal(file.payload, with: key))
    }

    /// Memory only changes once the disk write has succeeded.
    private func commit(_ change: (inout VaultFile) throws -> Void) throws {
        let previous = file
        do {
            try change(&file)
            try write()
        } catch {
            file = previous
            throw error
        }
    }

    private func write() throws { try Self.writeSecurely(JSONEncoder().encode(file), to: url) }

    static func writeSecurely(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        #if os(iOS)
        // Unreadable while the iPhone is locked, and kept out of iCloud backups: only this iPhone's chip could open it.
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        var file = url, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
        #else
        try data.write(to: url, options: .atomic)
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func load(_ url: URL) throws -> VaultFile {
        guard let file = try? JSONDecoder().decode(VaultFile.self, from: Data(contentsOf: url)) else { throw VaultError.damaged }
        guard file.version == 1 else { throw VaultError.unsupported }
        return file
    }

    private static func seal(_ contents: VaultContents, with key: SymmetricKey) throws -> Data {
        try AES.GCM.seal(JSONEncoder().encode(contents), using: key, authenticating: payloadTag).combined!
    }

    private static func unseal(_ sealed: Data, with key: SymmetricKey) throws -> VaultContents {
        guard let plain = try? AES.GCM.open(.init(combined: sealed), using: key, authenticating: payloadTag),
              let contents = try? JSONDecoder().decode(VaultContents.self, from: plain) else { throw VaultError.damaged }
        return contents
    }

    private static func pinKey(_ pin: String, salt: Data, iterations: Int, shared: SharedSecret?) -> SymmetricKey {
        var material = KeyDerivation.stretch(pin, salt: salt, iterations: iterations)
        shared?.withUnsafeBytes { material.append(contentsOf: $0) }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: material), salt: salt,
                                      info: Data("moneyjar.pin".utf8), outputByteCount: 32)
    }

    private static func lock(_ key: SymmetricKey, pin: String, useSecureEnclave: Bool) throws -> VaultFile.PINLock {
        let salt = KeyDerivation.randomBytes(16)
        var deviceKey: SecureEnclave.P256.KeyAgreement.PrivateKey?
        var ephemeral: P256.KeyAgreement.PrivateKey?
        var shared: SharedSecret?
        if useSecureEnclave {
            deviceKey = try .init()
            ephemeral = .init()
            shared = try ephemeral!.sharedSecretFromKeyAgreement(with: deviceKey!.publicKey)
        }
        let wrappingKey = pinKey(pin, salt: salt, iterations: KeyDerivation.iterations, shared: shared)
        return .init(salt: salt, iterations: KeyDerivation.iterations, deviceKey: deviceKey?.dataRepresentation,
                     ephemeralPublicKey: ephemeral?.publicKey.x963Representation,
                     wrappedKey: try AES.GCM.seal(key.data, using: wrappingKey).combined!)
    }

    private static func unlock(_ lock: VaultFile.PINLock, pin: String) throws -> SymmetricKey {
        guard (100_000...10_000_000).contains(lock.iterations) else { throw VaultError.damaged }
        var shared: SharedSecret?
        if let blob = lock.deviceKey, let ephemeral = lock.ephemeralPublicKey {
            // Fails if the file was copied from another Mac.
            do {
                shared = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob)
                    .sharedSecretFromKeyAgreement(with: .init(x963Representation: ephemeral))
            } catch { throw VaultError.damaged }
        }
        let wrappingKey = pinKey(pin, salt: lock.salt, iterations: lock.iterations, shared: shared)
        guard let raw = try? AES.GCM.open(.init(combined: lock.wrappedKey), using: wrappingKey) else { throw VaultError.wrongPIN }
        return SymmetricKey(data: raw)
    }
}

/// Slows down PIN guessing in the app: five free tries, then waits that double up to 15 minutes.
public struct AttemptLimiter: Codable {
    public private(set) var failures = 0
    public private(set) var blockedUntil: Date?

    public init() {}

    public static func load(_ url: URL) -> AttemptLimiter {
        (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url))) ?? .init()
    }

    public func save(_ url: URL) { try? VaultSession.writeSecurely(JSONEncoder().encode(self), to: url) }

    public func secondsLeft(now: Date = Date()) -> Int {
        max(0, Int((blockedUntil?.timeIntervalSince(now) ?? 0).rounded(.up)))
    }

    public mutating func recordFailure(now: Date = Date()) {
        failures += 1
        if failures >= 5 {
            blockedUntil = now.addingTimeInterval(min(900, 30 * pow(2, Double(min(failures - 5, 10)))))
        }
    }

    public mutating func reset() { self = .init() }
}
