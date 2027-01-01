package moneyjar.phone

import android.app.Activity
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import kotlinx.coroutines.suspendCancellableCoroutine
import moneyjar.core.DeviceKey
import moneyjar.core.LocalNetwork
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.security.Key
import java.security.KeyStore
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.coroutines.resume

private const val STORE = "AndroidKeyStore"
private fun key(alias: String): Key? = KeyStore.getInstance(STORE).apply { load(null) }.getKey(alias, null)

/** Ties PIN guessing to this phone. The key never leaves its secure hardware. */
object HardwareKey : DeviceKey {
    private const val ALIAS = "moneyjar.pin"

    override fun mix(input: ByteArray): ByteArray {
        val key = key(ALIAS) ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, STORE).run {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN).build())
            generateKey()
        }
        return Mac.getInstance("HmacSHA256").run { init(key); doFinal(input) }
    }
}

/** Fingerprint or face. The hardware uses this key only right after a match, and drops it when a new fingerprint or face is added. */
object Biometrics {
    private const val ALIAS = "moneyjar.biometric"
    class Failed : Exception()
    class UsePIN : Exception()

    fun available(context: Context): Boolean {
        val manager = context.getSystemService(BiometricManager::class.java) ?: return false
        @Suppress("DEPRECATION")
        val answer = if (Build.VERSION.SDK_INT >= 30) manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) else manager.canAuthenticate()
        return answer == BiometricManager.BIOMETRIC_SUCCESS
    }

    /** A cipher to wrap the data key with, under a new hardware key. */
    fun encrypting(): Cipher {
        val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256)
            .setUserAuthenticationRequired(true).setInvalidatedByBiometricEnrollment(true).build()
        val key: SecretKey = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run { init(spec); generateKey() }
        return Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key) }
    }

    fun decrypting(iv: ByteArray): Cipher =
        Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(ALIAS) ?: throw Failed(), GCMParameterSpec(128, iv)) }

    /** Shows the system's question. Returns null if the user cancelled. */
    suspend fun confirm(activity: Activity, title: String, cipher: Cipher): Cipher? = suspendCancellableCoroutine { waiting ->
        val cancel = CancellationSignal()
        waiting.invokeOnCancellation { cancel.cancel() }
        fun finish(result: Result<Cipher?>) { if (waiting.isActive) waiting.resumeWith(result) }
        val builder = BiometricPrompt.Builder(activity).setTitle(title)
            .setNegativeButton("Use PIN", activity.mainExecutor) { _, _ -> finish(Result.failure(UsePIN())) }
        if (Build.VERSION.SDK_INT >= 30) builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        builder.build().authenticate(BiometricPrompt.CryptoObject(cipher), cancel, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) = finish(Result.success(result.cryptoObject?.cipher))
            override fun onAuthenticationError(code: Int, text: CharSequence?) = finish(
                if (code == BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED || code == BiometricPrompt.BIOMETRIC_ERROR_CANCELED) Result.success(null) else Result.failure(Failed()))
        })
    }
}

/** Keeps syncing on Wi-Fi or Ethernet, even when the phone prefers mobile data because that Wi-Fi has no internet. */
class WifiNetwork(context: Context) : LocalNetwork {
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val discovery = context.getSystemService(NsdManager::class.java)

    override fun socket(): Socket {
        @Suppress("DEPRECATION")
        val local = connectivity.allNetworks.firstOrNull { network ->
            connectivity.getNetworkCapabilities(network)?.let {
                (it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || it.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) && !it.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
            } == true
        }
        // None while this phone is the hotspot that the Mac uses, and then an ordinary socket reaches it.
        return local?.socketFactory?.createSocket() ?: Socket()
    }

    @Suppress("DEPRECATION")
    override fun find(service: String): InetSocketAddress? {
        val done = CountDownLatch(1)
        var found: InetSocketAddress? = null
        val wanted = NsdServiceInfo().apply { serviceName = service; serviceType = "_moneyjar._tcp" }
        try {
            discovery.resolveService(wanted, object : NsdManager.ResolveListener {
                override fun onResolveFailed(info: NsdServiceInfo, error: Int) = done.countDown()
                override fun onServiceResolved(info: NsdServiceInfo) {
                    val addresses: List<InetAddress> = if (Build.VERSION.SDK_INT >= 34) info.hostAddresses else listOfNotNull(info.host)
                    (addresses.firstOrNull { it is Inet4Address } ?: addresses.firstOrNull())?.let { found = InetSocketAddress(it, info.port) }
                    done.countDown()
                }
            })
            done.await(6, TimeUnit.SECONDS)
        } catch (_: RuntimeException) { return null }
        return found
    }
}
