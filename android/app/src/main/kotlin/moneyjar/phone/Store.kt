package moneyjar.phone

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import moneyjar.core.*
import java.io.File
import javax.crypto.Cipher

sealed interface SyncStatus {
    data object Idle : SyncStatus
    data object Syncing : SyncStatus
    data class Synced(val at: Long) : SyncStatus
    data class Failed(val why: String) : SyncStatus
}

/** Locking, saving and syncing. Everything here runs on the main thread, except the slow parts inside `withContext`. */
class Store(private val folder: File, private val device: DeviceKey, network: LocalNetwork, private val deviceName: String,
            private val scope: CoroutineScope, private val schedule: (AppData) -> Unit) {
    enum class Phase { Setup, Locked, Unlocked }

    private val path = File(folder, "data.vault")
    private val limiterPath = File(folder, "attempts.json")
    private val client = SyncClient(network)
    private var session: VaultSession? = null

    var phase by mutableStateOf(if (path.exists()) Phase.Locked else Phase.Setup); private set
    var contents by mutableStateOf(VaultContents(AppData())); private set
    var biometricsOn by mutableStateOf(false); private set
    var limiter by mutableStateOf(try { SwiftJson.decode(AttemptLimiter.serializer(), limiterPath.readBytes()) } catch (_: Exception) { AttemptLimiter() }); private set
    var alert by mutableStateOf<String?>(null)
    /** Amounts are hidden after every unlock, until they're shown with a fingerprint, face or the PIN. */
    var revealed by mutableStateOf(false); private set
    private var hiding: Job? = null

    var syncStatus by mutableStateOf<SyncStatus>(SyncStatus.Idle); private set
    /** Goes up at every lock, so work started before one can tell. */
    private var unlocks by mutableIntStateOf(0)
    private var syncAgain = false
    private var pendingSync: Job? = null

    init { Money.isHidden = { !revealed } }

    val data: AppData get() = contents.data
    val mac: SyncPeer? get() = contents.sync.mac
    val hidden: HiddenEMIs get() = contents.sync.hidden
    /** The data without hidden EMIs, for everything that shows EMIs. */
    val shown: AppData get() = if (hidden.isEmpty) data else data.copy(loans = data.loans.filter { !hidden.hides(it.id) })
    /** The expenses to list. Totals still count the ones left out. */
    fun listed(expenses: List<Expense>) = expenses.filter { e -> e.emi?.let { !hidden.hides(it.loanID) } ?: true }
    private val snapshot: SyncSnapshot get() = SyncSnapshot(data, contents.sync.stamps)

    // Locking

    suspend fun setUp(pin: String, then: () -> Unit = {}) {
        try {
            val fresh = VaultContents()
            adopt(withContext(Dispatchers.IO) { VaultSession.create(path, pin, fresh, device) }, fresh)
            // Nothing to hide yet.
            reveal()
            then()
        } catch (e: Exception) { alert = "Couldn't create your data file. ${e.message.orEmpty()}" }
    }

    /** Returns a message to show when the PIN is refused. */
    suspend fun unlock(pin: String): String? = tryPIN(pin) { (session, contents) -> if (phase == Phase.Locked) adopt(session, contents) }

    /** Wrong tries count towards the same limit as on the lock screen. */
    suspend fun reveal(pin: String): String? {
        val asked = unlocks
        return tryPIN(pin) { if (phase == Phase.Unlocked && unlocks == asked) reveal() }
    }

    private suspend fun tryPIN(pin: String, then: (Pair<VaultSession, VaultContents>) -> Unit): String? {
        if (limiter.secondsLeft() > 0) return null
        return try {
            val opened = withContext(Dispatchers.IO) { VaultSession.open(path, pin, device) }
            limit(AttemptLimiter())
            then(opened)
            null
        } catch (e: VaultError.WrongPIN) {
            limit(limiter.failed())
            e.message
        } catch (e: VaultError) { e.message
        } catch (_: Exception) { "This phone's secure storage didn't answer. Try again." }
    }

    private fun limit(next: AttemptLimiter) {
        limiter = next
        try { VaultSession.writeSafely(limiterPath, SwiftJson.encode(AttemptLimiter.serializer(), next)) } catch (_: java.io.IOException) {}
    }

    val biometricIV: ByteArray? get() = VaultSession.biometricIV(path)

    /** Opens the file again even to show amounts, so only the hardware's own check counts. */
    suspend fun openWith(cipher: Cipher) {
        val asked = unlocks
        val (session, contents) = withContext(Dispatchers.IO) { VaultSession.open(path, cipher, device) }
        limit(AttemptLimiter())
        if (unlocks != asked) return
        if (phase == Phase.Locked) adopt(session, contents) else if (phase == Phase.Unlocked) reveal()
    }

    private fun adopt(session: VaultSession, contents: VaultContents) {
        this.session = session
        this.contents = contents
        biometricsOn = session.biometricsEnabled
        phase = Phase.Unlocked
        schedule(shown)
    }

    fun lock() {
        if (phase != Phase.Unlocked) return
        unlocks++
        session = null
        contents = VaultContents(AppData())
        alert = null
        hide()
        pendingSync?.cancel()
        syncStatus = SyncStatus.Idle
        syncAgain = false
        phase = Phase.Locked
    }

    fun hide() { hiding?.cancel(); revealed = false }

    /** They hide themselves after 5 minutes. */
    private fun reveal() {
        revealed = true
        hiding?.cancel()
        hiding = scope.launch { delay(300_000); revealed = false }
    }

    /** Sets the locked data aside (never deletes it) so a new PIN can be created. */
    fun startOver() {
        if (path.renameTo(File(folder, "data-set-aside-${System.currentTimeMillis() / 1000}.vault"))) {
            limit(AttemptLimiter())
            phase = Phase.Setup
            schedule(AppData())
        } else alert = "Couldn't start over."
    }

    /** Takes a while, as guessing a PIN is slow on purpose. */
    suspend fun changePIN(old: String, new: String): String? {
        val session = session ?: return null
        return try { withContext(Dispatchers.IO) { session.changePIN(old, new) }; null } catch (e: Exception) { e.message }
    }

    fun setBiometrics(cipher: Cipher?) {
        try { if (cipher != null) session?.enableBiometrics(cipher) else session?.disableBiometrics() } catch (_: Exception) { alert = "That didn't work. Try again." }
        biometricsOn = session?.biometricsEnabled ?: false
    }

    // Data

    /** Every change is written to disk straight away. If that fails, the change is dropped and the user is told. */
    fun update(change: AppData.() -> AppData): Boolean {
        val next = data.change()
        if (next == data) return phase == Phase.Unlocked
        val stamped = snapshot.applying(next)
        if (!commit(VaultContents(next, contents.sync.copy(stamps = stamped.stamps)))) return false
        schedule(shown)
        if (mac != null) {
            // A moment's wait, so several quick changes go together.
            pendingSync?.cancel()
            pendingSync = scope.launch { delay(1000); sync() }
        }
        return true
    }

    private fun commit(next: VaultContents): Boolean {
        val session = session ?: return false
        return try { session.save(next); contents = next; true } catch (e: Exception) { alert = "That change wasn't saved. ${e.message.orEmpty()}"; false }
    }

    private fun commitSync(change: SyncState.() -> SyncState) = commit(contents.copy(sync = contents.sync.change()))

    fun remindersChanged() { if (phase == Phase.Unlocked) schedule(shown) }

    // Syncing

    /** Returns a message if it didn't work. */
    suspend fun connect(link: PairingLink, secret: String): String? {
        val asked = unlocks; val id = contents.sync.deviceID
        return try {
            val peer = withContext(Dispatchers.IO) { client.pair(link, secret, id, deviceName) }
            if (phase != Phase.Unlocked || unlocks != asked) return "MoneyJar was locked. Try again."
            if (!commitSync { copy(mac = peer) }) return "The connection wasn't saved."
            sync()
            null
        } catch (e: CancellationException) { throw e
        } catch (e: SyncError) { e.message
        } catch (_: Exception) { SyncError.Interrupted().message }
    }

    fun disconnect() {
        commitSync { copy(mac = null) }
        syncStatus = SyncStatus.Idle
    }

    /** Runs on its own, so closing a screen can't stop a sync halfway. */
    fun sync(): Job = scope.launch { syncNow() }

    private suspend fun syncNow() {
        if (mac == null) return
        if (syncStatus == SyncStatus.Syncing) { syncAgain = true; return }
        syncStatus = SyncStatus.Syncing
        val asked = unlocks
        do {
            syncAgain = false
            val mac = mac ?: run { syncStatus = SyncStatus.Idle; return }
            val device = contents.sync.deviceID; val sent = snapshot
            val result = try { Result.success(withContext(Dispatchers.IO) { client.sync(sent, mac, device) }) } 
            catch (e: CancellationException) { throw e } catch (e: SyncError) { Result.failure(e) } catch (_: Exception) { Result.failure(SyncError.Interrupted()) }
            // Locking, or connecting to another Mac, makes the answer to this call useless.
            if (unlocks != asked) return
            if (this.mac != mac) { syncAgain = true; continue }
            val answer = result.getOrElse { syncStatus = SyncStatus.Failed(it.message.orEmpty()); return }
            if (answer.hidden != hidden) { commitSync { copy(hidden = answer.hidden) }; schedule(shown) }
            answer.snapshot?.let { theirs ->
                // Something may have been added here while waiting; merging keeps it, and sends it next.
                val merged = snapshot.merged(theirs)
                if (!commit(VaultContents(merged.data, contents.sync.copy(stamps = merged.stamps)))) { syncStatus = SyncStatus.Failed("The changes weren't saved."); return }
                schedule(shown)
                if (!merged.digest.contentEquals(theirs.digest)) syncAgain = true
            }
            syncStatus = SyncStatus.Synced(System.currentTimeMillis())
        } while (syncAgain)
    }

    /** Runs while the app is open, which is how changes made on the Mac arrive. */
    suspend fun keepSyncing() {
        while (true) { sync().join(); delay(15_000) }
    }
}
