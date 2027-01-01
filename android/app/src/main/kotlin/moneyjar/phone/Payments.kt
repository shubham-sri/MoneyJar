package moneyjar.phone

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import moneyjar.core.*
import java.time.LocalDate

@Composable
fun PaymentsScreen() {
    val store = LocalStore.current; val nav = LocalNav.current; val d = store.data
    var adding by remember { mutableStateOf(false) }
    PageFrame("Payments", actions = {
        Box {
            IconAction(R.drawable.ic_add, "Add") { adding = true }
            DropdownMenu(adding, { adding = false }, containerColor = colors.card) {
                DropdownMenuItem({ Text("New recurring payment") }, { adding = false; nav.form { RecurringForm(null) } })
                if (!store.hidden.all) DropdownMenuItem({ Text("New EMI") }, { adding = false; nav.form { LoanForm(null) } })
            }
        }
    }) {
        Section("Recurring") {
            if (d.recurring.isEmpty()) {
                Empty("Add your rent, cook, maid or subscriptions, and get a reminder before each one.")
                ActionRow("Add a payment") { nav.form { RecurringForm(null) } }
            }
            for (item in d.recurring.map { d.nextDue(it) }.sortedBy { it.due }) Box(Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) {
                DueRow(item.recurring.name, item, item.amount, { nav.form { RecurringForm(item) } }) { nav.form { PayRecurringForm(item) } }
            }
        }
        if (!store.hidden.all) Section("EMIs") {
            if (store.shown.loans.isEmpty()) Empty("Add a loan or a purchase you're paying off monthly.")
            for (loan in store.shown.loans) {
                val next = d.nextEMI(loan)
                Row48(Modifier.clickable(role = Role.Button) { nav.open(Page.OfLoan(loan.id)) }) {
                    Column(Modifier.weight(1f)) {
                        Text(loan.title, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Quiet(next?.dueText ?: "Paid off", color = if (next?.status() == DueStatus.Overdue) colors.spent else colors.quiet)
                    }
                    next?.let { AmountText(Money.format(it.instalment.amount), weight = FontWeight.SemiBold) }
                    Glyph(R.drawable.ic_chevron_right, tint = colors.quiet)
                }
            }
        }
    }
}

@Composable
fun LoanScreen(id: ID) {
    val store = LocalStore.current; val nav = LocalNav.current; val d = store.data
    val loan = store.shown.loans.firstOrNull { it.id == id } ?: return PageFrame("EMI", nav::back) { Text("This EMI was deleted.", color = colors.quiet) }
    val emis = d.emis(loan)
    PageFrame(loan.title, nav::back, actions = { TextButton({ nav.form { LoanForm(loan) } }) { Text("Edit") } }) {
        Section {
            ValueRow("Still owed", Money.format(d.outstanding(loan)))
            ValueRow("Monthly EMI", Money.format(loan.emi))
            ValueRow("Interest", "${Loan.formatRate(loan.rate)}% a year")
            ValueRow("Paid", "${emis.count { it.isPaid }} of ${emis.size}")
            emis.firstOrNull { !it.isPaid }?.let { next -> ActionRow("Mark ${next.due.yearMonth.name} EMI as paid") { nav.form { PayEMIForm(next) } } }
        }
        Section("Schedule") {
            for (emi in emis) Row48 {
                Glyph(if (emi.isPaid) R.drawable.ic_check_circle else R.drawable.ic_radio_button_unchecked, if (emi.isPaid) "Paid" else "Not paid", tint = if (emi.isPaid) colors.accent else colors.quiet)
                Text(emi.due.short, Modifier.weight(1f))
                AmountText(Money.format(emi.payment?.amount ?: emi.instalment.amount), color = if (emi.isPaid) colors.quiet else colors.text)
            }
        }
    }
}

/** The part that EMIs and recurring payments share. */
@Composable
private fun PayForm(title: String, usual: Paise, account: ID?, note: String, onPay: AppData.(Paise, Moment, ID?, String?) -> AppData, more: @Composable ColumnScope.() -> Unit = {}) {
    val store = LocalStore.current
    var amount by remember { mutableStateOf(Money.plain(usual)) }
    var date by remember { mutableStateOf(LocalDate.now()) }
    var accountID by remember { mutableStateOf(account) }
    var reference by remember { mutableStateOf("") }
    FormFrame(title, "Save", Money.parse(amount) != null && Reference.isFine(reference), {
        Money.parse(amount)?.let { paise -> store.update { onPay(paise, Moment.picked(date), accountID, reference.ifEmpty { null }) } } ?: false
    }) {
        Section(note = note) { AmountField(amount) { amount = it } }
        Section(note = "This adds an expense to Transactions. MoneyJar doesn't send the money.") {
            AccountRow("Paid from", accountID) { accountID = it }
            DateRow("Paid on", date) { date = it }
            ReferenceRow(reference) { reference = it }
        }
        more()
    }
}

@Composable
fun PayEMIForm(emi: EMI) = PayForm("Mark EMI as paid", emi.instalment.amount, emi.loan.accountID, "${emi.loan.title}, EMI ${emi.instalment.number}, due ${emi.due.long}",
                                   { amount, date, account, reference -> payEMI(emi, amount, date, account, reference) })

@Composable
fun PayRecurringForm(item: RecurringDue) {
    val store = LocalStore.current; val nav = LocalNav.current
    PayForm("Mark as paid", item.recurring.amount, item.recurring.accountID, "${item.recurring.name}, due ${item.due.long}. Changing the amount changes only this payment.",
            { amount, date, account, reference -> payRecurring(item, amount, date, account, reference) }) {
        Section(note = "Moves on to the next one without recording an expense.") { ActionRow("Skip this one") { if (store.update { skipRecurring(item) }) nav.closeForm() } }
    }
}

@Composable
fun RecurringForm(item: RecurringDue?) {
    val store = LocalStore.current; val nav = LocalNav.current; val gate = LocalGate.current; val old = item?.recurring
    var name by remember { mutableStateOf(old?.name ?: "") }
    var amount by remember { mutableStateOf(old?.let { Money.plain(it.amount) } ?: "") }
    var every by remember { mutableStateOf(old?.every ?: Recurring.Every.month) }
    var nextDue by remember { mutableStateOf(item?.due ?: LocalDate.now()) }
    var remindDays by remember { mutableStateOf(if (old == null) 1 else old.remindDays) }
    var categoryID by remember { mutableStateOf(old?.categoryID) }
    var newCategory by remember { mutableStateOf("") }
    var accountID by remember { mutableStateOf(old?.accountID) }
    var confirmDelete by remember { mutableStateOf(false) }
    FormFrame(if (item == null) "New payment" else "Edit payment", if (item == null) "Add" else "Save", name.isNotBlank() && Money.parse(amount) != null, {
        val saved = store.update {
            val (names, added) = categories.adding(newCategory)
            copy(categories = names).saveRecurring(item, name.trim(), Money.parse(amount) ?: 0, every, nextDue, remindDays, added ?: categoryID, accountID)
        }
        if (saved && remindDays != null) gate.askForReminders()
        saved
    }) {
        Section { AmountField(amount) { amount = it } }
        Section {
            FieldRow("For", name, "Rent, cook, maid…", trailing = if (item != null) null else ({
                ChooseMenu(Recurring.suggestions.map { it.first }) { chosen ->
                    name = chosen
                    val category = Recurring.suggestions.first { it.first == chosen }.second
                    categoryID = store.data.categories.firstOrNull { it.name == category }?.id
                }
            })) { name = it }
            NameRows("Category", store.data.categories, categoryID, newCategory, { categoryID = it }, { newCategory = it })
            AccountRow("Paid from", accountID) { accountID = it }
        }
        Section(note = if (remindDays == null) "No reminder." else "Reminders come at 9 in the morning.") {
            PickerRow("Repeats", Recurring.Every.entries.map { it to it.title }, every) { every = it }
            DateRow("Next due", nextDue, Recurring.earliestDue(item?.due), null) { nextDue = it }
            PickerRow("Remind me", Recurring.reminderChoices.map { it to Recurring.reminderTitle(it) }, remindDays) { remindDays = it }
        }
        if (item != null) Section { ActionRow("Delete payment", danger = true) { confirmDelete = true } }
    }
    if (confirmDelete && old != null) ConfirmDialog("Delete “${old.name}”?", "It won't be due any more. Payments already in Transactions are kept.", "Delete payment", { confirmDelete = false }) {
        if (store.update { deleteRecurring(old.id) }) nav.closeForm()
    }
}

@Composable
fun LoanForm(loan: Loan?) {
    val store = LocalStore.current; val nav = LocalNav.current; val gate = LocalGate.current
    var amount by remember { mutableStateOf(loan?.let { Money.plain(it.principal) } ?: "") }
    var provider by remember { mutableStateOf(loan?.provider ?: "") }
    var name by remember { mutableStateOf(loan?.name ?: "") }
    var rate by remember { mutableStateOf(loan?.let { Loan.formatRate(it.rate) } ?: "") }
    var tenure by remember { mutableStateOf(loan?.tenure?.toString() ?: "") }
    var startDate by remember { mutableStateOf(loan?.startDate?.day() ?: LocalDate.now()) }
    var dueDay by remember { mutableIntStateOf(loan?.dueDay ?: 5) }
    var firstOffset by remember { mutableIntStateOf(loan?.firstOffset ?: 1) }
    var customEMI by remember { mutableStateOf(loan?.customEMI?.let { Money.plain(it) } ?: "") }
    var accountID by remember { mutableStateOf(loan?.accountID) }
    /** null until it's chosen, which then follows the dates. */
    var paidBefore by remember { mutableStateOf(loan?.paidBefore) }
    var confirmDelete by remember { mutableStateOf(false) }
    val start = Moment.picked(startDate, loan?.startDate)
    val id = remember { loan?.id ?: newID() }

    // What the form describes so far, or null while something is missing.
    val draft = run {
        val principal = Money.parse(amount) ?: return@run null
        val yearly = Loan.parseRate(rate) ?: return@run null
        val months = tenure.toIntOrNull()?.takeIf { it in 1..Loan.MAX_TENURE } ?: return@run null
        if (provider.isBlank() || (customEMI.isNotEmpty() && Money.parse(customEMI) == null)) return@run null
        val result = Loan(id, name.trim(), provider.trim(), principal, yearly, months, start, dueDay, firstOffset, Money.parse(customEMI), 0, accountID)
        val schedule = result.schedule()
        result.copy(paidBefore = minOf(paidBefore ?: schedule.count { it.due < LocalDate.now() }, schedule.size))
    }
    val covers = draft?.emiCoversLoan ?: true
    FormFrame(if (loan == null) "New EMI" else "Edit EMI", if (loan == null) "Add" else "Save", draft != null && covers, {
        (draft != null && store.update { copy(loans = loans.saving(draft)) }).also { if (it) gate.askForReminders() }
    }) {
        Section {
            FieldRow("Loan amount", amount, "₹2,00,000", Typing.Amount, isMoney = true) { amount = it }
            FieldRow("Provider", provider, "Bajaj Finance") { provider = it }
            FieldRow("What it's for", name, "Optional") { name = it }
        }
        Section(note = if (!covers) "That EMI is too low to pay off the loan in this time." else draft?.let { "${Money.format(it.emi)} a month" }, noteIsProblem = !covers) {
            FieldRow("Interest, % a year", rate, "0 for no-cost", Typing.Amount) { rate = it }
            FieldRow("Months", tenure, "36", Typing.Digits) { tenure = it }
            FieldRow("Lender's EMI", customEMI, draft?.let { Money.format(it.calculatedEMI) } ?: "Optional", Typing.Amount, isMoney = true) { customEMI = it }
        }
        Section(note = "EMIs already paid aren't added to Transactions.") {
            DateRow("Start date", startDate, latest = null) { startDate = it }
            PickerRow("Due every month on", (1..31).map { it to "Day $it" }, dueDay) { dueDay = it }
            PickerRow("First EMI", (0..2).map { it to Loan(provider = "", principal = 1, rate = 0, tenure = 1, startDate = start, dueDay = dueDay, firstOffset = it).dueDate(1).short }, firstOffset) { firstOffset = it }
            PickerRow("Already paid", (0..(draft?.schedule()?.size ?: 0)).map { it to "$it" }, draft?.paidBefore ?: 0) { paidBefore = it }
            AccountRow("Paid from", accountID) { accountID = it }
        }
        if (loan != null) Section { ActionRow("Delete EMI", danger = true) { confirmDelete = true } }
    }
    if (confirmDelete && loan != null) ConfirmDialog("Delete “${loan.title}”?", "Its schedule is removed. Payments already in Transactions are kept.", "Delete EMI", { confirmDelete = false }) {
        if (store.update { deleteLoan(loan.id) }) { nav.closeForm(); nav.back() }
    }
}
