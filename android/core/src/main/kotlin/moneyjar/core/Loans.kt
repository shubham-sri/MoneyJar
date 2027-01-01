package moneyjar.core

import kotlinx.serialization.Serializable
import java.time.LocalDate
import java.time.LocalTime
import java.time.YearMonth
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToLong

/** A loan or purchase being paid off in monthly instalments. */
@Serializable
data class Loan(
    override val id: ID = newID(),
    /** What it's for. The provider is shown when empty. */
    val name: String = "", val provider: String, val principal: Paise,
    /** Yearly interest in hundredths of a percent: 10.5% is 1050. */
    val rate: Int,
    /** Number of monthly instalments. */
    val tenure: Int, val startDate: Moment,
    /** Day of the month, 1 to 31. Shorter months use their last day. */
    val dueDay: Int,
    /** Months from the start date's month to the first EMI. */
    val firstOffset: Int = 1,
    /** The lender's own EMI, when it differs from the calculated one. */
    val customEMI: Paise? = null,
    /** Instalments paid before the loan was added here. They have no transactions. */
    val paidBefore: Int = 0, val accountID: ID? = null,
) : Record {
    val title: String get() = name.ifEmpty { provider }
    private val monthlyRate: Double get() = rate / 120_000.0

    /** The standard reducing-balance EMI, to the nearest rupee as lenders do. */
    val calculatedEMI: Paise get() {
        if (tenure <= 0) return 0
        val p = principal.toDouble(); val r = monthlyRate; val n = tenure.toDouble()
        val exact = if (r == 0.0) p / n else p * r * (1 + r).pow(n) / ((1 + r).pow(n) - 1)
        return max((exact / 100).roundToLong() * 100, 100)
    }
    val emi: Paise get() = customEMI ?: calculatedEMI

    fun dueDate(number: Int): LocalDate {
        val month = startDate.day().yearMonth.plusMonths((firstOffset + number - 1).toLong())
        return month.atDay(min(max(dueDay, 1), month.lengthOfMonth()))
    }

    /** Every instalment. The last one clears whatever rounding left behind. Empty when the EMI doesn't even cover the interest. */
    fun schedule(): List<Instalment> {
        if (principal <= 0 || tenure !in 1..MAX_TENURE) return emptyList()
        val emi = emi
        var balance = principal
        val list = mutableListOf<Instalment>()
        for (number in 1..tenure) {
            val interest = (balance * monthlyRate).roundToLong()
            val part = if (number == tenure) balance else min(emi - interest, balance)
            if (part <= 0) return emptyList()
            balance -= part
            list += Instalment(number, dueDate(number), part, interest, balance)
            if (balance == 0L) break
        }
        return list
    }

    /** False when a lender's EMI is too small to clear the loan within the tenure. */
    val emiCoversLoan: Boolean get() = schedule().lastOrNull()?.let { customEMI == null || it.amount <= emi + emi / 2 } ?: false

    companion object {
        const val REMINDER_DAYS = 3
        const val MAX_TENURE = 480

        /** Reads "10.5" as 1050. Zero is allowed, for no-cost EMIs. */
        fun parseRate(text: String): Int? {
            val match = Regex("^([0-9]{1,2})(?:\\.([0-9]{0,2}))?$").find(text.filter { !it.isWhitespace() && it != '%' }) ?: return null
            return match.groupValues[1].toInt() * 100 + match.groupValues[2].padEnd(2, '0').toInt()
        }

        fun formatRate(rate: Int): String = "${rate / 100}.${(rate % 100).toString().padStart(2, '0')}".trimEnd('0').trimEnd('.')
    }
}

data class Instalment(val number: Int, val due: LocalDate, val principal: Paise, val interest: Paise, val balance: Paise) {
    val amount: Paise get() = principal + interest
}

enum class DueStatus { Paid, Overdue, DueSoon, Upcoming }

/** Something to pay by a certain day: an EMI or a recurring payment. */
interface DueItem {
    val due: LocalDate
    val isPaid: Boolean
    /** Whole days until it's due; negative once it's late. */
    fun daysLeft(today: LocalDate = LocalDate.now()): Int = ChronoUnit.DAYS.between(today, due).toInt()
    fun status(today: LocalDate = LocalDate.now()): DueStatus {
        val days = daysLeft(today)
        return when { isPaid -> DueStatus.Paid; days < 0 -> DueStatus.Overdue; days <= Loan.REMINDER_DAYS -> DueStatus.DueSoon; else -> DueStatus.Upcoming }
    }
}

data class EMI(val loan: Loan, val instalment: Instalment, override val isPaid: Boolean, val payment: Expense?) : DueItem {
    val id: String get() = "emi-${loan.id}-${instalment.number}"
    override val due: LocalDate get() = instalment.due
}

data class PaymentReminder(val id: String, val fireAt: Moment, val title: String, val amount: Paise, val due: LocalDate, val isEMI: Boolean)

/** 9 in the morning, this many days before. */
internal fun reminderTime(due: LocalDate, days: Int): Moment =
    Moment.ofMillis(due.minusDays(days.toLong()).atTime(LocalTime.of(9, 0)).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli())

fun AppData.emis(loan: Loan): List<EMI> {
    val payments = HashMap<Int, Expense>()
    for (e in expenses) e.emi?.let { if (it.loanID == loan.id) payments.putIfAbsent(it.number, e) }
    return loan.schedule().map { EMI(loan, it, it.number <= loan.paidBefore || payments[it.number] != null, payments[it.number]) }
}

fun AppData.nextEMI(loan: Loan): EMI? = emis(loan).firstOrNull { !it.isPaid }

/** Principal still to be paid. */
fun AppData.outstanding(loan: Loan): Paise = emis(loan).sumOf { if (it.isPaid) 0 else it.instalment.principal }

fun AppData.emisDue(month: YearMonth): List<EMI> =
    loans.flatMap { emis(it) }.filter { it.due.yearMonth == month }.sortedWith(compareBy({ it.due }, { it.loan.title }))

/** Unpaid and either late or due within the reminder window. */
fun AppData.emisNeedingAttention(today: LocalDate = LocalDate.now()): List<EMI> =
    loans.flatMap { emis(it) }.filter { it.status(today) in setOf(DueStatus.Overdue, DueStatus.DueSoon) }.sortedBy { it.due }

/** Records the payment as an expense in the "EMI" category. Does nothing if it's already paid. */
fun AppData.payEMI(emi: EMI, amount: Paise, date: Moment, accountID: ID?, reference: String?): AppData {
    val loan = loans.firstOrNull { it.id == emi.loan.id } ?: return this
    val all = emis(loan)
    if (all.firstOrNull { it.instalment.number == emi.instalment.number }?.isPaid != false) return this
    val (names, category) = categories.adding("EMI")
    return copy(categories = names, expenses = expenses + Expense(
        amount = amount, date = date, categoryID = category, accountID = accountID, reference = reference,
        note = "${loan.title} EMI ${emi.instalment.number} of ${all.size}", emi = EMILink(loan.id, emi.instalment.number)))
}

/** Removes the loan. Payments already made stay in Transactions. */
fun AppData.deleteLoan(id: ID) = copy(loans = loans.filter { it.id != id }, expenses = expenses.map { if (it.emi?.loanID == id) it.copy(emi = null) else it })
