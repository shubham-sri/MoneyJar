package moneyjar.phone

import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import moneyjar.core.*

@Composable
fun SettingsScreen() {
    val store = LocalStore.current; val nav = LocalNav.current; val gate = LocalGate.current; val reminders = LocalReminders.current; val context = LocalContext.current
    var confirmDisconnect by remember { mutableStateOf(false) }
    var details by remember { mutableStateOf(reminders.showsDetails) }
    // Permission can change in Android's settings while this is open.
    var allowed by remember { mutableStateOf(reminders.allowed) }
    LaunchedEffect(Unit) { while (true) { allowed = reminders.allowed; delay(1000) } }
    PageFrame("Settings", hasAmounts = false) {
        val hiddenNote = if (store.hidden.isEmpty) "" else " ${if (store.hidden.all) "EMIs" else "Some EMIs"} are hidden on this phone, as chosen on your Mac. Totals still count their payments."
        Section("Sync", (if (store.mac == null) "On your Mac, open MoneyJar and choose Phone in the sidebar to get a QR code."
                         else "Syncs while MoneyJar is open and unlocked on both, on the same Wi-Fi. If the same record was changed on both, the later change is kept.") + hiddenNote) {
            store.mac?.let { mac ->
                ValueRow("Connected to", mac.name)
                SyncLine(Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
                ActionRow("Sync now", enabled = store.syncStatus != SyncStatus.Syncing) { store.sync() }
                ActionRow("Disconnect", danger = true) { confirmDisconnect = true }
            } ?: ActionRow("Connect to your Mac") { nav.form { ConnectForm() } }
        }
        Section {
            LinkRow("Accounts") { nav.open(Page.Accounts) }
            LinkRow("Expense categories") { nav.open(Page.Names(false)) }
            LinkRow("Income sources") { nav.open(Page.Names(true)) }
        }
        Section("Reminders", "For ${if (store.hidden.all) "" else "EMIs and "}recurring payments. Reminders can appear while MoneyJar is locked, so the name and amount are left out unless you turn this on.") {
            if (allowed) ValueRow("Payment reminders", "On")
            else ActionRow("Turn on payment reminders") { context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)) }
            SwitchRow("Show name and amount", details) { details = it; reminders.showsDetails = it; store.remindersChanged() }
        }
        Section("Security") {
            if (gate.biometricsAvailable) SwitchRow("Unlock with fingerprint or face", store.biometricsOn) { gate.setBiometrics(it) }
            ActionRow("Change PIN") { nav.form { PINForm() } }
            ActionRow("Lock now") { lock(store, nav) }
        }
    }
    if (confirmDisconnect) ConfirmDialog("Disconnect from ${store.mac?.name ?: "your Mac"}?", "Your data stays on both devices, but changes won't sync any more.", "Disconnect", { confirmDisconnect = false }, store::disconnect)
}

@Composable
private fun PINForm() {
    val store = LocalStore.current; val nav = LocalNav.current; val scope = rememberCoroutineScope()
    var current by remember { mutableStateOf("") }
    var pin by remember { mutableStateOf("") }
    var again by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    FormFrame("Change PIN", "Change", current.isNotEmpty() && PINRule.isValid(pin) && !PINRule.isWeak(pin) && pin == again && !busy, {
        busy = true
        scope.launch { message = store.changePIN(current, pin); busy = false; if (message == null) nav.closeForm() }
        false
    }) {
        Section(note = PINRule.problem(pin, again) ?: message, noteIsProblem = true) {
            FieldRow("Current PIN", current, "PIN", Typing.PIN) { current = it }
            FieldRow("New PIN", pin, "At least 6 digits", Typing.PIN) { pin = it }
            FieldRow("New PIN again", again, "Type it again", Typing.PIN) { again = it }
        }
    }
}

@Composable
fun AccountsScreen() {
    val d = LocalStore.current.data; val nav = LocalNav.current
    PageFrame("Accounts", nav::back, actions = { IconAction(R.drawable.ic_add, "New account") { nav.form { AccountForm(null) } } }) {
        Section {
            if (d.accounts.isEmpty()) Empty("Add the accounts you pay from.")
            val left = d.leftByAccount().associate { it.id to it.amount }
            for (account in d.accounts) Row48(Modifier.clickable(role = Role.Button) { nav.form { AccountForm(account) } }) {
                Column(Modifier.weight(1f)) { Text(account.title); Text(account.detail, color = colors.quiet, style = MaterialTheme.typography.bodySmall) }
                val amount = left[account.id] ?: 0
                AmountText("${Money.format(amount)} left", color = if (amount < 0) colors.spent else colors.quiet)
            }
        }
    }
}

@Composable
fun AccountForm(account: Account?) {
    val store = LocalStore.current; val nav = LocalNav.current
    var title by remember { mutableStateOf(account?.title ?: "") }
    var bank by remember { mutableStateOf(account?.bank ?: "") }
    var last4 by remember { mutableStateOf(account?.last4 ?: "") }
    var opening by remember { mutableStateOf(account?.opening?.let { Money.plain(it) } ?: "") }
    var confirmDelete by remember { mutableStateOf(false) }
    val amount = Money.parseOrZero(opening)
    // What the account will show with the balance typed in the form.
    val left = if (account == null || amount == null) null else (store.data.leftByAccount().firstOrNull { it.id == account.id }?.amount ?: 0) - (store.data.account(account.id)?.opening ?: 0) + amount
    FormFrame(if (account == null) "New account" else "Edit account", if (account == null) "Add" else "Save", title.isNotBlank() && bank.isNotBlank() && last4.length in setOf(0, 4) && amount != null, {
        store.update { copy(accounts = accounts.saving((account ?: Account(title = "", bank = "")).copy(
            title = title.trim(), bank = bank.trim(), last4 = last4.ifEmpty { null }, opening = amount?.takeIf { it > 0 }))) }
    }) {
        Section {
            FieldRow("Title", title, "Salary account") { title = it }
            FieldRow("Bank", bank, "HDFC Bank", trailing = { ChooseMenu(Account.commonBanks) { bank = it } }) { bank = it }
            FieldRow("Last 4 digits", last4, "Optional", Typing.Digits) { text -> last4 = text.filter { it in '0'..'9' }.takeLast(4) }
        }
        Section(note = "Optional. What was in the account before the first thing you recorded here." + (left?.let { "\n${Money.format(it)} left now, including jars kept here. Compare this with your bank." } ?: "")) {
            FieldRow("Opening balance", opening, "₹0", Typing.Amount, isMoney = true) { opening = it }
        }
        if (account != null) Section { ActionRow("Delete account", danger = true) { confirmDelete = true } }
    }
    if (confirmDelete && account != null) ConfirmDialog("Delete “${account.title}”?", "Records that use it are kept without an account." + if (account.opening == null) "" else " Its opening balance is removed.",
                                                        "Delete account", { confirmDelete = false }) { if (store.update { deleteAccount(account.id) }) nav.closeForm() }
}

@Composable
fun NamesScreen(isIncome: Boolean) {
    val store = LocalStore.current; val nav = LocalNav.current
    var name by remember { mutableStateOf("") }
    var toDelete by remember { mutableStateOf<NamedItem?>(null) }
    PageFrame(if (isIncome) "Income sources" else "Expense categories", nav::back, hasAmounts = false) {
        Section {
            FieldRow(if (isIncome) "New source" else "New category", name, "Name", trailing = {
                TextButton({
                    if (store.update { if (isIncome) copy(incomeSources = incomeSources.adding(name).first) else copy(categories = categories.adding(name).first) }) name = ""
                }, enabled = name.isNotBlank()) { Text("Add") }
            }) { name = it }
        }
        Section {
            for (item in if (isIncome) store.data.incomeSources else store.data.categories) Row48 {
                Text(item.name, Modifier.weight(1f))
                IconAction(R.drawable.ic_delete, "Delete ${item.name}") { toDelete = item }
            }
        }
    }
    toDelete?.let { item ->
        ConfirmDialog("Delete “${item.name}”?", "Records that use it are kept.", "Delete", { toDelete = null }) { store.update { if (isIncome) deleteIncomeSource(item.id) else deleteCategory(item.id) } }
    }
}
