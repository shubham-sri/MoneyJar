import CommonCrypto
import CryptoKit
import Foundation

enum KeyDerivation {
    static let iterations = 600_000

    static func randomBytes(_ count: Int) -> Data {
        SymmetricKey(size: .init(bitCount: count * 8)).withUnsafeBytes { Data($0) }
    }

    /// PBKDF2-HMAC-SHA256: slow on purpose, so guessing a PIN or passphrase is expensive.
    static func stretch(_ secret: String, salt: Data, iterations: Int) -> Data {
        let password = Array(secret.precomposedStringWithCanonicalMapping.utf8)
        var output = [UInt8](repeating: 0, count: 32)
        let status = password.withUnsafeBufferPointer { pw in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pw.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) }, pw.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                    &output, output.count)
            }
        }
        precondition(status == kCCSuccess, "PBKDF2 failed")
        return Data(output)
    }
}

extension SymmetricKey {
    var data: Data { withUnsafeBytes { Data($0) } }
}
