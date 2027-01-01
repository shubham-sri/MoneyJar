package moneyjar.phone

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import moneyjar.core.*
import java.time.LocalDate
import java.time.YearMonth

private class Entry(val date: Moment, val title: String, val detail: String, val icon: Int, val amount: Paise, val isIncome: Boolean = false, val form: @Composable () -> Unit)

private val Accounted.countsIn: String? get() = if (shift == 0) null else "counts in ${accountingMonth.name}"
private fun join(vararg parts: String?) = parts.filterNotNull().joinToString(", ")

private fun entries(store: Store, month: YearMonth): List<Entry> {
    val d = store.data
    return store.listed(d.expensesIn(month)).map { e ->
        val name = d.categoryName(e.categoryID)
        Entry(e.date, e.note.ifEmpty { name }, join(e.countsIn, name.takeIf { e.note.isNotEmpty() }, d.account(e.accountID)?.title), categoryIcon(name), e.amount) { TransactionForm(expense = e) }
    } + d.incomesIn(month).map { i ->
        val name = d.sourceName(i.sourceID)
        Entry(i.date, i.note.ifEmpty { name }, join(i.countsIn, name.takeIf { i.note.isNotEmpty() }, d.account(i.accountID)?.title), R.drawable.ic_south_west, i.amount, true) { TransactionForm(income = i) }
    } + d.jarTransfersIn(month).map { Entry(it.date, "Self transfer", d.route(it), R.drawable.ic_swap_horiz, it.amount) { JarEntryForm(it) } } +
        d.transfersIn(month).map { Entry(it.date, "Self transfer", join(d.route(it), it.note.ifEmpty { null }), R.drawable.ic_swap_horiz, it.amount) { TransferForm(it) } }
}

@Composable
fun TransactionsScreen() {
    val store = LocalStore.current; val nav = LocalNav.current
    var month by remember { mutableStateOf(YearMonth.now()) }
    var search by remember { mutableStateOf("") }
    val list = entries(store, month).filter { e ->
        search.isBlank() || (listOf(e.title, e.detail) + if (store.revealed) listOf(Money.exact(e.amount), Money.plain(e.amount)) else emptyList()).any { it.contains(search.trim(), ignoreCase = true) }
    }.sortedByDescending { it.date }
    PageFrame("Transactions", actions = { AddMenu() }) {
        TextField(search, { search = it }, Modifier.fillMaxWidth(), placeholder = { Text("Search this month") }, leadingIcon = { Glyph(R.drawable.ic_search) }, singleLine = true,
                  trailingIcon = { if (search.isNotEmpty()) IconAction(R.drawable.ic_close, "Clear search") { search = "" } }, shape = RoundedCornerShape(14.dp),
                  colors = TextFieldDefaults.colors(focusedContainerColor = colors.card, unfocusedContainerColor = colors.card,
                                                    focusedIndicatorColor = androidx.compose.ui.graphics.Color.Transparent, unfocusedIndicatorColor = androidx.compose.ui.graphics.Color.Transparent))
        MonthBar(month) { month = it }
        if (list.isEmpty()) Section { Empty(if (search.isNotBlank()) "Nothing matches." else "${if (store.hidden.isEmpty) "Nothing recorded" else "Nothing to show"} in ${month.name}.") }
        for ((day, items) in list.groupBy { it.date.day() }) Section(day.weekday) { for (e in items) MoneyRow(e.icon, e.title, e.detail, e.amount, e.isIncome) { nav.form(e.form) } }
    }
}

@Composable
fun TransactionForm(isIncome: Boolean = false, expense: Expense? = null, income: Income? = null) {
    val store = LocalStore.current; val nav = LocalNav.current; val d = store.data
    val receives = isIncome || income != null; val old: Accounted? = expense ?: income
    val word = if (receives) "income" else "expense"
    var amount by remember { mutableStateOf((expense?.amount ?: income?.amount)?.let { Money.plain(it) } ?: "") }
    var date by remember { mutableStateOf(old?.date?.day() ?: LocalDate.now()) }
    var shift by remember { mutableIntStateOf(old?.shift ?: 0) }
    var nameID by remember { mutableStateOf(expense?.categoryID ?: income?.sourceID) }
    var newName by remember { mutableStateOf("") }
    var accountID by remember { mutableStateOf(expense?.accountID ?: income?.accountID) }
    var reference by remember { mutableStateOf(expense?.reference ?: income?.reference ?: "") }
    var note by remember { mutableStateOf(expense?.note ?: income?.note ?: "") }
    var confirmDelete by remember { mutableStateOf(false) }

    fun save(): Boolean {
        val paise = Money.parse(amount) ?: return false
        val moment = Moment.picked(date, old?.date); val month = shift.takeIf { it != 0 }; val ref = reference.ifEmpty { null }
        return store.update {
            if (receives) {
                val (names, added) = incomeSources.adding(newName)
                copy(incomeSources = names, incomes = incomes.saving((income ?: Income(amount = paise)).copy(
                    amount = paise, date = moment, monthShift = month, sourceID = added ?: nameID, accountID = accountID, reference = ref, note = note.trim())))
            } else {
                val (names, added) = categories.adding(newName)
                copy(categories = names, expenses = expenses.saving((expense ?: Expense(amount = paise)).copy(
                    amount = paise, date = moment, monthShift = month, categoryID = added ?: nameID, accountID = accountID, reference = ref, note = note.trim())))
            }
        }
    }

    FormFrame("${if (old == null) "Add" else "Edit"} $word", if (old == null) "Add" else "Save", Money.parse(amount) != null && Reference.isFine(reference), ::save) {
        Section { AmountField(amount) { amount = it } }
        Section(note = if (shift != 0) "Monthly totals use this month. The transaction keeps its own date." else null) {
            NameRows(if (receives) "Source" else "Category", if (receives) d.incomeSources else d.categories, nameID, newName, { nameID = it }, { newName = it })
            AccountRow(if (receives) "Received in" else "Paid from", accountID) { accountID = it }
            DateRow("Date", date) { date = it }
            PickerRow("Counts in", listOf(-1, 0, 1).map { it to date.yearMonth.plusMonths(it.toLong()).nameAndYear }, shift) { shift = it }
        }
        Section { FieldRow("Note", note, "Optional") { note = it }; ReferenceRow(reference) { reference = it } }
        if (old != null) Section { ActionRow("Delete $word", danger = true) { confirmDelete = true } }
    }
    if (confirmDelete) ConfirmDialog("Delete this $word?", if (expense?.emi != null) "The EMI will go back to unpaid." else if (expense?.recurring != null) "The recurring payment will go back to unpaid." else "This can't be undone.",
                                     "Delete $word", { confirmDelete = false }) {
        if (store.update { copy(expenses = expenses.filter { it.id != expense?.id }, incomes = incomes.filter { it.id != income?.id }) }) nav.closeForm()
    }
}

@Composable
fun TransferForm(transfer: Transfer?) {
    val store = LocalStore.current; val nav = LocalNav.current
    var amount by remember { mutableStateOf(transfer?.let { Money.plain(it.amount) } ?: "") }
    var fromID by remember { mutableStateOf(transfer?.fromID) }
    var toID by remember { mutableStateOf(transfer?.toID) }
    var date by remember { mutableStateOf(transfer?.date?.day() ?: LocalDate.now()) }
    var reference by remember { mutableStateOf(transfer?.reference ?: "") }
    var note by remember { mutableStateOf(transfer?.note ?: "") }
    var confirmDelete by remember { mutableStateOf(false) }
    val same = fromID != null && fromID == toID
    FormFrame(if (transfer == null) "Self transfer" else "Edit self transfer", if (transfer == null) "Add" else "Save",
              Money.parse(amount) != null && fromID != null && toID != null && !same && Reference.isFine(reference), {
        val paise = Money.parse(amount) ?: 0
        store.update { copy(transfers = transfers.saving((transfer ?: Transfer(amount = paise)).copy(
            amount = paise, date = Moment.picked(date, transfer?.date), fromID = fromID, toID = toID, reference = reference.ifEmpty { null }, note = note.trim()))) }
    }) {
        Section { AmountField(amount) { amount = it } }
        Section(note = if (same) "Choose two different accounts." else "Moves the amount between your accounts here. It isn't counted as income or spending, and MoneyJar doesn't send the money.", noteIsProblem = same) {
            AccountRow("From", fromID) { fromID = it }
            AccountRow("To", toID) { toID = it }
            if (store.data.accounts.size < 2) ActionRow("Add an account") { nav.form { AccountForm(null) } }
        }
        Section { DateRow("Date", date) { date = it }; FieldRow("Note", note, "Optional") { note = it }; ReferenceRow(reference) { reference = it } }
        if (transfer != null) Section { ActionRow("Delete transfer", danger = true) { confirmDelete = true } }
    }
    if (confirmDelete) ConfirmDialog("Delete this transfer?", "This can't be undone.", "Delete transfer", { confirmDelete = false }) {
        if (store.update { copy(transfers = transfers.filter { it.id != transfer?.id }) }) nav.closeForm()
    }
}

/** Changes money already put in or taken out of a jar. */
@Composable
fun JarEntryForm(entry: JarEntry) {
    val store = LocalStore.current; val nav = LocalNav.current; val d = store.data
    var amount by remember { mutableStateOf(Money.plain(entry.amount)) }
    var accountID by remember { mutableStateOf(entry.accountID) }
    var date by remember { mutableStateOf(entry.date.day()) }
    var reference by remember { mutableStateOf(entry.reference ?: "") }
    var note by remember { mutableStateOf(entry.note) }
    var confirmDelete by remember { mutableStateOf(false) }
    val jar = d.jar(entry.jarID); val takenOut = entry.kind == JarEntry.Kind.withdrawal
    val result = Money.parse(amount)?.takeIf { Reference.isFine(reference) }?.let {
        entry.copy(amount = it, accountID = accountID, date = Moment.picked(date, entry.date), reference = reference.ifEmpty { null }, note = note.trim())
    }
    val overdraws = result != null && d.overdraws(result)
    FormFrame(if (takenOut) "Edit money taken out" else "Edit self transfer", "Save", result != null && !overdraws, {
        // Left alone if the other device deleted it meanwhile.
        result != null && store.update { copy(entries = entries.map { if (it.id == result.id) result else it }) }
    }) {
        Section(note = if (overdraws) "The jar would hold less than nothing with this amount." else null, noteIsProblem = true) { AmountField(amount) { amount = it } }
        Section(note = "To change the account this jar is kept in, edit the jar.") {
            AccountRow(if (takenOut) "Goes back to" else "From", accountID) { accountID = it }
            ValueRow(if (takenOut) "Taken out of" else "To jar", jar?.name ?: "")
            d.account(jar?.bankID)?.let { ValueRow("Kept in", it.title) }
        }
        Section { DateRow("Date", date) { date = it }; FieldRow("Note", note, "Optional") { note = it }; ReferenceRow(reference) { reference = it } }
        Section { ActionRow("Delete entry", danger = true) { confirmDelete = true } }
    }
    if (confirmDelete) ConfirmDialog("Delete this entry?", "It's removed from the jar's history and from Transactions.", "Delete entry", { confirmDelete = false }) {
        if (store.update { copy(entries = entries.filter { it.id != entry.id }) }) nav.closeForm()
    }
}
