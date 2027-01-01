package moneyjar.core

import kotlinx.serialization.Serializable
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.GeneralSecurityException
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec
import kotlin.math.ceil
import kotlin.math.min
import kotlin.math.pow

sealed class VaultError(message: String) : Exception(message) {
    class WrongPIN : VaultError("That PIN didn't match.")
    class Damaged : VaultError("The data file can't be read. It may be damaged, or it was made on another device.")
    class Unsupported : VaultError("This data was saved by a newer version of MoneyJar.")
}

@Serializable
data class VaultContents(val data: AppData = AppData.starter(), val sync: SyncState = SyncState())

/** A key that can't leave this phone's secure hardware, so a copied file can't be attacked elsewhere. */
fun interface DeviceKey { fun mix(input: ByteArray): ByteArray }

/** What is on disk. Everything personal is inside `payload`, encrypted with a random data key, which is stored only in wrapped form. */
@Serializable
internal data class VaultFile(val version: Int = 1, val pin: PINLock, val biometric: BiometricLock? = null, val payload: String) {
    @Serializable
    data class PINLock(val salt: String, val iterations: Int, val wrappedKey: String)
    /** The data key, encrypted by a hardware key that needs a fingerprint or face. */
    @Serializable
    data class BiometricLock(val iv: String, val wrappedKey: String)
}

/** An unlocked vault. Dropping it drops the data key. */
class VaultSession private constructor(private val path: File, private val key: ByteArray, private var file: VaultFile, private val device: DeviceKey) {
    val biometricsEnabled: Boolean get() = file.biometric != null

    fun save(contents: VaultContents) = commit(file.copy(payload = seal(contents, key)))

    fun changePIN(current: String, new: String) {
        unlock(file.pin, current, device)
        commit(file.copy(pin = lock(key, new, device)))
    }

    /** `cipher` is ready to encrypt with a hardware key, and the user has just confirmed it. */
    fun enableBiometrics(cipher: Cipher) = commit(file.copy(biometric = VaultFile.BiometricLock(cipher.iv.base64, cipher.doFinal(key).base64)))
    fun disableBiometrics() = commit(file.copy(biometric = null))

    /** Memory only changes once the disk write has succeeded. */
    private fun commit(next: VaultFile) { write(path, next); file = next }

    companion object {
        private const val ITERATIONS = 600_000
        private val payloadTag = "moneyjar.vault.v1".encodeToByteArray()

        fun create(path: File, pin: String, contents: VaultContents, device: DeviceKey): VaultSession {
            val key = randomBytes(32)
            val file = VaultFile(pin = lock(key, pin, device), payload = seal(contents, key))
            write(path, file)
            return VaultSession(path, key, file, device)
        }

        fun open(path: File, pin: String, device: DeviceKey): Pair<VaultSession, VaultContents> = load(path).let { finish(path, it, unlock(it.pin, pin, device), device) }

        /** The `iv` needed to prepare the cipher for `open`, or null if fingerprint or face isn't on. */
        fun biometricIV(path: File): ByteArray? = try { load(path).biometric?.iv?.bytes } catch (_: VaultError) { null }

        fun open(path: File, cipher: Cipher, device: DeviceKey): Pair<VaultSession, VaultContents> {
            val file = load(path)
            return finish(path, file, cipher.doFinal((file.biometric ?: throw VaultError.Damaged()).wrappedKey.bytes), device)
        }

        private fun finish(path: File, file: VaultFile, key: ByteArray, device: DeviceKey) = VaultSession(path, key, file, device) to unseal(file.payload, key)

        private fun load(path: File): VaultFile {
            val file = try { SwiftJson.decode(VaultFile.serializer(), path.readBytes()) } catch (_: Exception) { throw VaultError.Damaged() }
            if (file.version != 1) throw VaultError.Unsupported()
            return file
        }

        private fun write(path: File, file: VaultFile) = writeSafely(path, SwiftJson.encode(VaultFile.serializer(), file))

        /** The old file stays whole until the new one is on disk. */
        fun writeSafely(path: File, bytes: ByteArray) {
            path.parentFile?.mkdirs()
            val fresh = File(path.path + ".new")
            FileOutputStream(fresh).use { it.write(bytes); it.fd.sync() }
            Files.move(fresh.toPath(), path.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        }

        private fun lock(key: ByteArray, pin: String, device: DeviceKey): VaultFile.PINLock {
            val salt = randomBytes(16)
            return VaultFile.PINLock(salt.base64, ITERATIONS, gcm(Cipher.ENCRYPT_MODE, pinKey(pin, salt, ITERATIONS, device), key).base64)
        }

        private fun unlock(lock: VaultFile.PINLock, pin: String, device: DeviceKey): ByteArray {
            if (lock.iterations !in 100_000..10_000_000) throw VaultError.Damaged()
            val wrapping = pinKey(pin, lock.salt.bytes, lock.iterations, device)
            return try { gcm(Cipher.DECRYPT_MODE, wrapping, lock.wrappedKey.bytes) } catch (_: GeneralSecurityException) { throw VaultError.WrongPIN() }
        }

        private fun pinKey(pin: String, salt: ByteArray, iterations: Int, device: DeviceKey): ByteArray {
            // Slow on purpose, so guessing a PIN is expensive.
            val stretched = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(PBEKeySpec(pin.toCharArray(), salt, iterations, 256)).encoded
            return hkdf(stretched + device.mix(stretched), salt, "moneyjar.pin")
        }

        private fun seal(contents: VaultContents, key: ByteArray) =
            gcm(Cipher.ENCRYPT_MODE, key, SwiftJson.encode(VaultContents.serializer(), contents), payloadTag).base64

        private fun unseal(payload: String, key: ByteArray): VaultContents =
            try { SwiftJson.decode(VaultContents.serializer(), gcm(Cipher.DECRYPT_MODE, key, payload.bytes, payloadTag)) } catch (_: Exception) { throw VaultError.Damaged() }

        /** AES-256-GCM, with the nonce in front. */
        private fun gcm(mode: Int, key: ByteArray, input: ByteArray, tag: ByteArray? = null): ByteArray {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val nonce = if (mode == Cipher.ENCRYPT_MODE) randomBytes(12) else input.copyOf(12)
            cipher.init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
            tag?.let { cipher.updateAAD(it) }
            return if (mode == Cipher.ENCRYPT_MODE) nonce + cipher.doFinal(input) else cipher.doFinal(input, 12, input.size - 12)
        }

        private fun randomBytes(count: Int) = ByteArray(count).also { SecureRandom().nextBytes(it) }
        private val ByteArray.base64: String get() = Base64.getEncoder().encodeToString(this)
        private val String.bytes: ByteArray get() = Base64.getDecoder().decode(this)
    }
}

/** Slows down PIN guessing in the app: five free tries, then waits that double up to 15 minutes. */
@Serializable
data class AttemptLimiter(val failures: Int = 0, val blockedUntil: Long = 0) {
    fun secondsLeft(now: Long = System.currentTimeMillis()): Int = ceil((blockedUntil - now) / 1000.0).toInt().coerceAtLeast(0)

    fun failed(now: Long = System.currentTimeMillis()): AttemptLimiter {
        val count = failures + 1
        return AttemptLimiter(count, if (count < 5) blockedUntil else now + (min(900.0, 30 * 2.0.pow(min(count - 5, 10))) * 1000).toLong())
    }
}
