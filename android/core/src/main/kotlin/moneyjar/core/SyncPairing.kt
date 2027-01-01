package moneyjar.core

import kotlinx.serialization.Serializable
import java.net.URLDecoder
import java.util.Base64

/** Which EMIs this phone keeps off its screens, as chosen on the Mac. They still sync, so totals stay the same. */
@Serializable
data class HiddenEMIs(val all: Boolean = false, val loans: Set<ID> = emptySet()) {
    val isEmpty: Boolean get() = !all && loans.isEmpty()
    fun hides(loan: ID) = all || loan in loans
}

/** The Mac this phone syncs with. Lives inside the encrypted vault. */
@Serializable
data class SyncPeer(
    val id: ID, val name: String,
    /** Random key both devices got when they were connected, in Base64. Without it the other side is refused. */
    val key: String, val address: SyncAddress,
)

@Serializable
data class SyncAddress(
    val publicKey: String,
    /** Bonjour name, which keeps working when the Mac's IP address changes. */
    val service: String, val hosts: List<String>, val port: Int,
)

/** What syncing needs to remember. */
@Serializable
data class SyncState(val deviceID: ID = newID(), val stamps: Map<String, Stamp> = emptyMap(), val mac: SyncPeer? = null,
                     /** Kept after disconnecting, so that doesn't show them. */
                     val hidden: HiddenEMIs = HiddenEMIs())

sealed class SyncError(message: String) : Exception(message) {
    class BadCode : SyncError("This isn't a MoneyJar connection code.")
    class ExpiredCode : SyncError("This code has expired or was already used. Make a new one on your Mac.")
    class WrongSecret(val triesLeft: Int) : SyncError("That didn't match. " + if (triesLeft == 1) "1 try left." else "$triesLeft tries left.")
    class NotConnected : SyncError("Your Mac no longer recognises this phone. Disconnect here, then scan a new code.")
    class NotFound : SyncError("Couldn't reach your Mac. Open and unlock MoneyJar on it, and check that both devices are on the same Wi-Fi.")
    class Insecure : SyncError("The connection couldn't be verified, so nothing was synced.")
    class WrongClock : SyncError("The clocks on the two devices are more than a day apart. Correct the date and time, then sync again.")
    class NewerVersion : SyncError("The two devices have different versions of MoneyJar. Update both, then sync again.")
    class NotSaved : SyncError("The other device couldn't save the changes. Try again.")
    class Interrupted : SyncError("The connection was lost. Try again.")
}

/** What the QR code says: where the Mac is and how to recognise it. It never holds the password or key. */
data class PairingLink(val macName: String, val token: String, val address: SyncAddress) {
    companion object {
        private const val PREFIX = "moneyjar://pair?"

        fun parse(raw: String): PairingLink {
            val text = raw.trim()
            if (!text.startsWith(PREFIX)) throw SyncError.BadCode()
            val values = HashMap<String, String>()
            for (part in text.removePrefix(PREFIX).split('&')) {
                // URLDecoder would turn a plus into a space, which Swift leaves as it is.
                val value = try { URLDecoder.decode(part.substringAfter('=', "").replace("+", "%2B"), "UTF-8") } catch (_: IllegalArgumentException) { throw SyncError.BadCode() }
                values.putIfAbsent(part.substringBefore('='), value)
            }
            if (values["v"] != "1") throw SyncError.NewerVersion()
            val key = try { Base64.getUrlDecoder().decode(values["k"] ?: "") } catch (_: IllegalArgumentException) { throw SyncError.BadCode() }
            val token = values["t"].orEmpty(); val service = values["s"].orEmpty(); val port = values["p"]?.toIntOrNull() ?: 0
            if (key.size != 32 || token.isEmpty() || service.isEmpty() || port !in 1..65535) throw SyncError.BadCode()
            return PairingLink((values["n"] ?: "Mac").take(60), token,
                               SyncAddress(Base64.getEncoder().encodeToString(key), service, values["h"].orEmpty().split(',').filter { it.isNotEmpty() }.take(6), port))
        }
    }
}
