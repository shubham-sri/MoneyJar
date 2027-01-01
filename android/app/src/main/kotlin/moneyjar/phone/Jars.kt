package moneyjar.phone

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import moneyjar.core.*
import java.time.LocalDate

@Composable
fun JarsScreen() {
    val d = LocalStore.current.data; val nav = LocalNav.current
    PageFrame("Jars", actions = { IconAction(R.drawable.ic_add, "New jar") { nav.form { JarForm(null) } } }) {
        Section {
            if (d.jars.isEmpty()) Empty("Make a jar for something you're saving for.")
            for (jar in d.jars) Row48(Modifier.clickable(role = Role.Button) { nav.open(Page.OfJar(jar.id)) }) {
                JarPicture(d.level(jar), colors.jar(jar.color), Modifier.padding(vertical = 4.dp).height(56.dp))
                Column(Modifier.weight(1f)) {
                    Text(jar.name, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Quiet("${Money.format(d.saved(jar.id).coerceAtLeast(0))} of ${Money.format(jar.goal)}")
                }
                Glyph(R.drawable.ic_chevron_right, tint = colors.quiet)
            }
        }
    }
}

@Composable
fun JarScreen(id: ID) {
    val d = LocalStore.current.data; val nav = LocalNav.current
    // It may have been deleted on the Mac while open here.
    val jar = d.jar(id) ?: return PageFrame("Jar", nav::back) { Text("This jar was deleted.", color = colors.quiet) }
    val saved = d.saved(id).coerceAtLeast(0)
    PageFrame(jar.name, nav::back, actions = { TextButton({ nav.form { JarForm(jar) } }) { Text("Edit") } }) {
        Card {
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(2.dp), Alignment.CenterHorizontally) {
                JarPicture(d.level(jar), colors.jar(jar.color), Modifier.height(150.dp))
                Spacer(Modifier.height(10.dp))
                AmountText(Money.format(saved), style = MaterialTheme.typography.headlineMedium, weight = FontWeight.Bold)
                AmountText("of ${Money.format(jar.goal)}", color = colors.quiet)
                d.account(jar.bankID)?.let { Quiet("Kept in ${it.title}") }
                d.projectedFinish(jar)?.let { Quiet("Full by ${it.nameAndYear}") }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button({ nav.form { PutForm(jar) } }, Modifier.weight(1f)) { Text("Put money") }
                OutlinedButton({ nav.form { TakeForm(jar) } }, Modifier.weight(1f), enabled = saved > 0) { Text("Take out") }
            }
        }
        Section("History") {
            val entries = d.entriesFor(id)
            if (entries.isEmpty()) Empty("Nothing yet.")
            for (entry in entries) {
                val out = entry.kind == JarEntry.Kind.withdrawal
                MoneyRow(if (out) R.drawable.ic_north_east else R.drawable.ic_south_west,
                         entry.note.ifEmpty { if (out) "Taken out" else if (entry.kind == JarEntry.Kind.monthly) "Monthly amount" else "Put in" },
                         listOfNotNull(entry.date.day().short, d.account(entry.accountID)?.let { "${if (out) "back to" else "from"} ${it.title}" }, entry.reference?.let { "ref $it" }).joinToString(", "),
                         entry.amount, !out) { nav.form { JarEntryForm(entry) } }
            }
        }
    }
}

@Composable
fun PutForm(jar: Jar) {
    val store = LocalStore.current; val context = LocalContext.current
    var useMonthly by remember { mutableStateOf(jar.monthly != null) }
    var custom by remember { mutableStateOf("") }
    var accountID by remember { mutableStateOf(jar.accountID) }
    var date by remember { mutableStateOf(LocalDate.now()) }
    var reference by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    var noUPIApp by remember { mutableStateOf(false) }
    val amount = if (useMonthly) jar.monthly else Money.parse(custom)
    FormFrame("Put money in ${jar.name}", "Record", amount != null && Reference.isFine(reference), {
        amount != null && store.update { copy(entries = entries + JarEntry(
            jarID = jar.id, amount = amount, kind = if (useMonthly) JarEntry.Kind.monthly else JarEntry.Kind.custom, date = Moment.picked(date), accountID = accountID,
            reference = reference.ifEmpty { null }, note = note.trim())) }
    }) {
        Section {
            jar.monthly?.let { PickerRow("Amount", listOf(true to "Monthly, ${Money.format(it)}", false to "Another amount"), useMonthly) { useMonthly = it } }
            if (!useMonthly) AmountField(custom) { custom = it }
        }
        jar.upiID?.let { upi ->
            Section(note = if (noUPIApp) "No UPI app opened. Pay $upi from your UPI app, then come back." else "Opens your UPI app with $upi filled in. Come back and enter the reference it gives you.") {
                ActionRow("Pay with a UPI app", enabled = amount != null) {
                    val pay = Intent(Intent.ACTION_VIEW, Uri.parse(UPI.link(upi, jar.payeeName ?: jar.name, amount ?: 0, jar.name)))
                    noUPIApp = pay.resolveActivity(context.packageManager) == null
                    if (!noUPIApp) context.startActivity(Intent.createChooser(pay, "Pay with"))
                }
            }
        }
        Section {
            AccountRow("From", accountID) { accountID = it }
            store.data.account(jar.bankID)?.let { ValueRow("To", it.title) }
            DateRow("Date", date) { date = it }
            FieldRow("Note", note, "Optional") { note = it }
            ReferenceRow(reference) { reference = it }
        }
    }
}

@Composable
fun TakeForm(jar: Jar) {
    val store = LocalStore.current; val available = store.data.saved(jar.id)
    var text by remember { mutableStateOf("") }
    var date by remember { mutableStateOf(LocalDate.now()) }
    var note by remember { mutableStateOf("") }
    var accountID by remember { mutableStateOf(jar.accountID) }
    val typed = Money.parse(text); val tooMuch = (typed ?: 0) > available
    FormFrame("Take out of ${jar.name}", "Take out", typed != null && !tooMuch, {
        typed != null && store.update { copy(entries = entries + JarEntry(
            jarID = jar.id, amount = typed, kind = JarEntry.Kind.withdrawal, date = Moment.picked(date), accountID = accountID, note = note.trim())) }
    }) {
        Section(note = if (tooMuch) "This jar only has ${Money.format(available)}." else "${Money.format(available)} in this jar", noteIsProblem = tooMuch) { AmountField(text) { text = it } }
        Section {
            AccountRow("Goes back to", accountID) { accountID = it }
            DateRow("Date", date) { date = it }
            FieldRow("Note", note, "Optional") { note = it }
        }
    }
}

@Composable
fun JarForm(jar: Jar?) {
    val store = LocalStore.current; val nav = LocalNav.current
    var name by remember { mutableStateOf(jar?.name ?: "") }
    var goal by remember { mutableStateOf(jar?.let { Money.plain(it.goal) } ?: "") }
    var monthly by remember { mutableStateOf(jar?.monthly?.let { Money.plain(it) } ?: "") }
    var accountID by remember { mutableStateOf(jar?.accountID) }
    var bankID by remember { mutableStateOf(jar?.bankID) }
    var upi by remember { mutableStateOf(jar?.upiID ?: "") }
    var payee by remember { mutableStateOf(jar?.payeeName ?: "") }
    var color by remember { mutableStateOf(jar?.color ?: "pine") }
    var confirmDelete by remember { mutableStateOf(false) }
    val upiOK = upi.isBlank() || UPI.isValidID(upi.trim())
    val past = jar?.let { j -> store.data.entries.count { it.jarID == j.id && it.kind != JarEntry.Kind.withdrawal } } ?: 0
    FormFrame(if (jar == null) "New jar" else "Edit jar", if (jar == null) "Make" else "Save",
              name.isNotBlank() && Money.parse(goal) != null && (monthly.isEmpty() || Money.parse(monthly) != null) && upiOK, {
        val paise = Money.parse(goal) ?: 0
        store.update { copy(jars = jars.saving((jar ?: Jar(name = "", goal = paise)).copy(
            name = name.trim(), goal = paise, monthly = Money.parse(monthly), accountID = accountID, bankID = bankID, upiID = upi.trim().ifEmpty { null },
            payeeName = if (upi.isBlank()) null else payee.trim().ifEmpty { null }, color = color))) }
    }) {
        Section {
            FieldRow("Name", name, "Goa trip") { name = it }
            FieldRow("Goal", goal, "₹50,000", Typing.Amount, isMoney = true) { goal = it }
            FieldRow("Monthly", monthly, "Optional", Typing.Amount, isMoney = true) { monthly = it }
            PickerRow("Colour", colors.jars.keys.map { it to it.replaceFirstChar(Char::uppercase) }, color) { color = it }
        }
        Section(note = if (bankID == jar?.bankID || past == 0) "The to account is where this jar's money is kept. The money counts there, and self transfers to the jar show it."
                       else "Saving also updates the $past self transfer${if (past == 1) "" else "s"} already made to this jar.") {
            AccountRow("Usually from", accountID) { accountID = it }
            AccountRow("To account", bankID) { bankID = it }
        }
        Section(note = if (upiOK) null else "That isn't a UPI ID. It looks like name@bank.", noteIsProblem = true) {
            FieldRow("UPI ID", upi, "Optional", Typing.Plain) { upi = it }
            if (upi.isNotBlank()) FieldRow("Name on UPI", payee, "Optional") { payee = it }
        }
        if (jar != null) Section { ActionRow("Delete jar", danger = true) { confirmDelete = true } }
    }
    if (confirmDelete && jar != null) ConfirmDialog("Delete “${jar.name}”?", if (store.mac == null) "Its history is deleted too." else "Its history is deleted too, here and on your Mac.", "Delete jar", { confirmDelete = false }) {
        if (store.update { deleteJar(jar.id) }) { nav.closeForm(); nav.back() }
    }
}
