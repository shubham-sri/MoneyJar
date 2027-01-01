package moneyjar.phone

import android.Manifest
import android.app.Application
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.sp
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import moneyjar.core.*
import java.time.YearMonth

class MoneyJarApp : Application() {
    val reminders by lazy { Reminders(this) }
    val nav = Nav()
    val store by lazy {
        val name = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)?.ifBlank { null } ?: Build.MODEL
        Store(filesDir, HardwareKey, WifiNetwork(this), name, MainScope(), reminders::schedule)
    }
}

enum class Tab(val title: String, val icon: Int) {
    Overview("Overview", R.drawable.ic_grid_view), Transactions("Transactions", R.drawable.ic_receipt_long), Jars("Jars", R.drawable.ic_jar),
    Payments("Payments", R.drawable.ic_calendar_clock), Settings("Settings", R.drawable.ic_settings)
}

/** A page opened from a tab. */
sealed interface Page {
    data class OfJar(val id: ID) : Page
    data class OfLoan(val id: ID) : Page
    data class OfCategory(val id: ID?, val month: YearMonth) : Page
    data object Accounts : Page
    data class Names(val isIncome: Boolean) : Page
}

/** What's on screen. It's forgotten at every lock. */
class Nav {
    var tab by mutableStateOf(Tab.Overview); private set
    val pages = mutableStateListOf<Page>()
    /** Forms over the page, the newest on top. */
    val forms = mutableStateListOf<Pair<Long, @Composable () -> Unit>>()
    private var count = 0L
    /** Asked for from the icon's menu. It waits for unlocking, and for an open form to close. */
    var pending by mutableStateOf<(@Composable () -> Unit)?>(null)
    val form get() = forms.lastOrNull()
    val canGoBack get() = forms.isNotEmpty() || pages.isNotEmpty() || tab != Tab.Overview

    fun go(next: Tab) { pages.clear(); tab = next }
    fun open(page: Page) { pages += page }
    fun form(content: @Composable () -> Unit) { forms += count++ to content }
    fun closeForm() { forms.removeLastOrNull() }
    fun back() { if (forms.isNotEmpty()) closeForm() else if (pages.isNotEmpty()) pages.removeAt(pages.lastIndex) else tab = Tab.Overview }
    fun clear() { forms.clear(); pages.clear() }
}

/** Asks for a fingerprint, face or permission, which needs the activity. */
interface Gate {
    val biometricsAvailable: Boolean
    fun reveal()
    fun unlock()
    fun setBiometrics(on: Boolean)
    fun askForReminders()
    /** From Android 17, reaching the Mac needs the user's permission. */
    fun withLocalNetwork(then: () -> Unit)
}

val LocalStore = staticCompositionLocalOf<Store> { error("No store") }
val LocalNav = staticCompositionLocalOf<Nav> { error("No navigation") }
val LocalGate = staticCompositionLocalOf<Gate> { error("No gate") }
val LocalReminders = staticCompositionLocalOf<Reminders> { error("No reminders") }

class MainActivity : ComponentActivity(), Gate {
    private val app get() = application as MoneyJarApp
    private val store get() = app.store
    private val nav get() = app.nav
    private var leftAt: Long? = null
    private var active by mutableStateOf(false)
    private var asking = false
    private var afterNetwork: (() -> Unit)? = null
    private val askNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) { store.remindersChanged() }
    private val askNetwork = registerForActivityResult(ActivityResultContracts.RequestPermission()) { afterNetwork?.invoke(); afterNetwork = null }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Keeps amounts out of the recent apps screen.
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false) else window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (savedInstanceState == null) read(intent)
        setContent { CompositionLocalProvider(LocalGate provides this) { Root(store, nav, app.reminders, active) } }
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); read(intent) }

    private fun read(intent: Intent) {
        when (intent.action) {
            ADD_EXPENSE -> nav.pending = { TransactionForm(isIncome = false) }
            ADD_INCOME -> nav.pending = { TransactionForm(isIncome = true) }
            PAYMENTS -> nav.go(Tab.Payments)
        }
    }

    override fun onStart() {
        super.onStart()
        // A minute's grace, so you can check a reference in your bank app halfway through a form.
        leftAt?.let { if (SystemClock.elapsedRealtime() - it > 60_000) lock(store, nav) }
        leftAt = null
        active = true
    }

    override fun onStop() {
        super.onStop()
        active = false
        leftAt = SystemClock.elapsedRealtime()
        store.hide()
    }

    override val biometricsAvailable get() = Biometrics.available(this)

    override fun unlock() = biometric("Unlock MoneyJar") {}
    override fun reveal() { if (biometricsAvailable && store.biometricsOn) biometric("Show your amounts") { nav.form { RevealForm() } } else nav.form { RevealForm() } }

    private fun biometric(title: String, usePIN: () -> Unit) = ask {
        try { store.openWith(Biometrics.confirm(this, title, Biometrics.decrypting(store.biometricIV ?: return@ask)) ?: return@ask)
        } catch (_: Biometrics.UsePIN) { usePIN()
        } catch (_: Exception) { store.alert = "Fingerprint or face didn't work. Use your PIN. If you changed them in Android's settings, turn this on again in MoneyJar's settings." }
    }

    override fun setBiometrics(on: Boolean) {
        if (!on) { store.setBiometrics(null); return }
        ask {
            try { Biometrics.confirm(this, "Unlock with fingerprint or face", Biometrics.encrypting())?.let { store.setBiometrics(it) }
            } catch (_: Biometrics.UsePIN) {
            } catch (_: Exception) { store.alert = "This phone couldn't set up fingerprint or face unlock for MoneyJar." }
        }
    }

    /** One question at a time. */
    private fun ask(work: suspend () -> Unit) {
        if (asking) return
        asking = true
        lifecycleScope.launch { try { work() } finally { asking = false } }
    }

    override fun askForReminders() { if (Build.VERSION.SDK_INT >= 33 && !app.reminders.allowed) askNotifications.launch(Manifest.permission.POST_NOTIFICATIONS) }

    override fun withLocalNetwork(then: () -> Unit) {
        if (Build.VERSION.SDK_INT < 37 || checkSelfPermission(Manifest.permission.ACCESS_LOCAL_NETWORK) == android.content.pm.PackageManager.PERMISSION_GRANTED) { then(); return }
        afterNetwork = then
        askNetwork.launch(Manifest.permission.ACCESS_LOCAL_NETWORK)
    }

    companion object {
        const val ADD_EXPENSE = "moneyjar.phone.ADD_EXPENSE"
        const val ADD_INCOME = "moneyjar.phone.ADD_INCOME"
        const val PAYMENTS = "moneyjar.phone.PAYMENTS"
    }
}

fun lock(store: Store, nav: Nav) { store.lock(); nav.clear() }

@Composable
fun Root(store: Store, nav: Nav, reminders: Reminders, active: Boolean) = MoneyJarTheme {
    CompositionLocalProvider(LocalStore provides store, LocalNav provides nav, LocalReminders provides reminders, LocalContentColor provides colors.text) {
        Surface(Modifier.fillMaxSize(), color = colors.page, contentColor = colors.text) {
            when (store.phase) { Store.Phase.Setup -> SetupScreen(); Store.Phase.Locked -> LockScreen(active); Store.Phase.Unlocked -> Tabs() }
        }
        store.alert?.let { AlertDialog({ store.alert = null }, { TextButton({ store.alert = null }) { Text("OK") } }, title = { Text("Something went wrong") }, text = { Text(it) }) }
        LaunchedEffect(active, store.phase, store.mac?.id) { if (active && store.phase == Store.Phase.Unlocked && store.mac != null) store.keepSyncing() }
        LaunchedEffect(active, store.phase, nav.pending, nav.form == null) {
            val form = nav.pending
            if (form != null && active && store.phase == Store.Phase.Unlocked && nav.form == null) { nav.pending = null; nav.form(form) }
        }
    }
}

@Composable
private fun Tabs() {
    val store = LocalStore.current; val nav = LocalNav.current
    BackHandler(nav.canGoBack) { nav.back() }
    Box(Modifier.fillMaxSize()) {
        Scaffold(containerColor = colors.page, contentWindowInsets = WindowInsets(0, 0, 0, 0), bottomBar = {
            NavigationBar(containerColor = colors.card) {
                val waiting = store.shown.emisNeedingAttention().size + store.data.recurringNeedingAttention().size
                for (tab in Tab.entries) NavigationBarItem(
                    nav.tab == tab, { nav.go(tab) },
                    { BadgedBox({ if (tab == Tab.Payments && waiting > 0) Badge(containerColor = colors.spent) { Text("$waiting") } }) { Glyph(tab.icon) } },
                    label = { Text(tab.title, maxLines = 1, softWrap = false, style = MaterialTheme.typography.labelSmall.copy(letterSpacing = 0.sp)) },
                    colors = NavigationBarItemDefaults.colors(selectedIconColor = colors.accent, selectedTextColor = colors.accent, indicatorColor = colors.well))
            }
        }) { padding ->
            Box(Modifier.padding(padding).consumeWindowInsets(padding)) {
                // A key for each page, so its scrolling and choices aren't carried over to another.
                key(nav.tab, nav.pages.lastOrNull()) {
                    when (val page = nav.pages.lastOrNull()) {
                        is Page.OfJar -> JarScreen(page.id)
                        is Page.OfLoan -> LoanScreen(page.id)
                        is Page.OfCategory -> CategoryScreen(page.id, page.month)
                        Page.Accounts -> AccountsScreen()
                        is Page.Names -> NamesScreen(page.isIncome)
                        null -> when (nav.tab) {
                            Tab.Overview -> OverviewScreen(); Tab.Transactions -> TransactionsScreen(); Tab.Jars -> JarsScreen()
                            Tab.Payments -> PaymentsScreen(); Tab.Settings -> SettingsScreen()
                        }
                    }
                }
            }
        }
        // All of them stay composed, so a form underneath keeps what was typed. The surface stops touches reaching it.
        for ((id, content) in nav.forms) key(id) { Surface(Modifier.fillMaxSize(), color = colors.page, contentColor = colors.text) { content() } }
    }
}
