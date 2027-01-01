package moneyjar.core

import kotlinx.serialization.Serializable
import java.time.LocalDate
import java.time.YearMonth

/** A payment that comes back, such as rent or a subscription. Each time it's paid, an expense is added. */
@Serializable
data class Recurring(
    override val id: ID = newID(), val name: String,
    /** The usual amount. It can be changed each time it's paid. */
    val amount: Paise, val every: Every = Every.month,
    /** When payment `firstNumber` is due. Later ones are counted from here, so the 31st stays the 31st after a short month. */
    val firstDue: Moment, val firstNumber: Int = 1, val skipped: List<Int> = emptyList(), val categoryID: ID? = null, val accountID: ID? = null,
    /** How many days before it's due to send a reminder. null for none. */
    val remindDays: Int? = null,
) : Record {
    @Serializable
    enum class Every(val title: String, val months: Int) {
        week("Every week", 0), month("Every month", 1), quarter("Every 3 months", 3), halfYear("Every 6 months", 6), year("Every year", 12)
    }

    fun dueDate(number: Int): LocalDate {
        val steps = (number - firstNumber).toLong()
        return firstDue.day().let { if (every == Every.week) it.plusDays(steps * 7) else it.plusMonths(steps * every.months) }
    }

    /** Moves the payment with this number, and all after it. Payments already made keep their numbers, so they stay paid. */
    fun reschedule(every: Every, nextDue: LocalDate, number: Int): Recurring =
        if (every == this.every && nextDue == dueDate(number)) this
        else copy(every = every, firstDue = Moment.startOf(nextDue), firstNumber = number, skipped = skipped.filter { it >= number })

    companion object {
        val reminderChoices: List<Int?> = listOf(null, 0, 1, 3, 7)
        fun reminderTitle(days: Int?) = when (days) { null -> "Never"; 0 -> "On the day"; 1 -> "1 day before"; else -> "$days days before" }

        /** Names to pick from, with the starter category each belongs to. */
        val suggestions: List<Pair<String, String?>> = listOf(
            "Rent" to "Rent", "Cook" to null, "Maid" to null, "Milk" to "Groceries", "Electricity" to "Bills", "Internet" to "Bills", "School fees" to null)

        /** A month back at most, so a wrong year doesn't create hundreds of late payments. */
        fun earliestDue(current: LocalDate?): LocalDate = LocalDate.now().minusMonths(1).let { if (current != null && current < it) current else it }
    }
}

/** One time a recurring payment is due. */
data class RecurringDue(val recurring: Recurring, val number: Int, override val due: LocalDate, val payment: Expense?) : DueItem {
    override val isPaid: Boolean get() = payment != null
    val amount: Paise get() = payment?.amount ?: recurring.amount
    val id: String get() = id(recurring.id, number)
    companion object { fun id(recurring: ID, number: Int) = "recurring-$recurring-$number" }
}

private fun AppData.payments(item: Recurring): Map<Int, Expense> {
    val found = HashMap<Int, Expense>()
    for (e in expenses) e.recurring?.let { if (it.recurringID == item.id) found.putIfAbsent(it.number, e) }
    return found
}

/** Paid and unpaid, leaving out skipped ones, oldest first. */
private fun AppData.dues(item: Recurring, through: LocalDate): List<RecurringDue> {
    val paid = payments(item); val skipped = item.skipped.toSet()
    return (item.firstNumber until item.firstNumber + 2000).asSequence().map { it to item.dueDate(it) }.takeWhile { it.second <= through }
        .filter { it.first !in skipped }.map { (number, due) -> RecurringDue(item, number, due, paid[number]) }.toList()
}

private val sooner = compareBy<RecurringDue>({ it.due }, { it.recurring.name })

fun AppData.nextDue(item: Recurring): RecurringDue {
    val done = payments(item).keys + item.skipped
    val number = generateSequence(item.firstNumber) { it + 1 }.first { it !in done }
    return RecurringDue(item, number, item.dueDate(number), null)
}

fun AppData.recurringDue(month: YearMonth): List<RecurringDue> =
    recurring.flatMap { dues(it, month.atEndOfMonth()) }.filter { it.due >= month.atDay(1) }.sortedWith(sooner)

/** Unpaid and either late or due within the reminder window. */
fun AppData.recurringNeedingAttention(today: LocalDate = LocalDate.now()): List<RecurringDue> =
    recurring.flatMap { dues(it, today.plusDays(Loan.REMINDER_DAYS.toLong())) }.filter { !it.isPaid }.sortedWith(sooner)

/** Reminders for EMIs and recurring payments together. Soonest first. */
fun AppData.paymentReminders(now: Moment = Moment.now(), limit: Int = 60): List<PaymentReminder> {
    val emis = loans.flatMap { emis(it) }.filter { !it.isPaid }
        .map { PaymentReminder(it.id, reminderTime(it.due, Loan.REMINDER_DAYS), it.loan.title, it.instalment.amount, it.due, true) }
    val others = recurring.filter { it.remindDays != null }.flatMap { dues(it, now.day().plusYears(1)) }.filter { !it.isPaid }
        .map { PaymentReminder(it.id, reminderTime(it.due, it.recurring.remindDays!!), it.recurring.name, it.recurring.amount, it.due, false) }
    return (emis + others).filter { it.fireAt > now }.sortedBy { it.fireAt }.take(limit)
}

/** Records the payment as an expense. Does nothing if it's already paid. */
fun AppData.payRecurring(item: RecurringDue, amount: Paise, date: Moment, accountID: ID?, reference: String?): AppData {
    val current = recurring.firstOrNull { it.id == item.recurring.id } ?: return this
    if (payments(current).containsKey(item.number)) return this
    return copy(expenses = expenses + Expense(amount = amount, date = date, categoryID = current.categoryID, accountID = accountID, reference = reference,
                                              note = current.name, recurring = RecurringLink(current.id, item.number)))
}

/** Adds a recurring payment, or changes the one `item` belongs to from that payment on. */
fun AppData.saveRecurring(item: RecurringDue?, name: String, amount: Paise, every: Recurring.Every, nextDue: LocalDate, remindDays: Int?,
                          categoryID: ID?, accountID: ID?): AppData =
    if (item == null) copy(recurring = recurring + Recurring(name = name, amount = amount, every = every, firstDue = Moment.startOf(nextDue),
                                                             categoryID = categoryID, accountID = accountID, remindDays = remindDays))
    // It may have been deleted on the other device meanwhile.
    else copy(recurring = recurring.map {
        if (it.id != item.recurring.id) it
        else it.copy(name = name, amount = amount, remindDays = remindDays, categoryID = categoryID, accountID = accountID).reschedule(every, nextDue, item.number)
    })

/** Passes over one payment without recording anything. */
fun AppData.skipRecurring(item: RecurringDue) =
    copy(recurring = recurring.map { if (it.id == item.recurring.id && item.number !in it.skipped) it.copy(skipped = it.skipped + item.number) else it })

/** Payments already made stay in Transactions. */
fun AppData.deleteRecurring(id: ID) =
    copy(recurring = recurring.filter { it.id != id }, expenses = expenses.map { if (it.recurring?.recurringID == id) it.copy(recurring = null) else it })
