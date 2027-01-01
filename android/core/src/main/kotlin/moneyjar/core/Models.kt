package moneyjar.core

import kotlinx.serialization.Serializable
import java.time.LocalDate
import java.time.YearMonth
import java.util.Locale
import java.util.UUID

/** All money is stored as whole paise, so totals never pick up rounding errors. */
typealias Paise = Long

/** A UUID in capitals, as Swift writes it. */
typealias ID = String

fun newID(): ID = UUID.randomUUID().toString().uppercase(Locale.ROOT)

interface Record { val id: ID }

/** Counts in the month of its date, or in the month before or after it: a salary paid on 31 January can count in February. */
interface Accounted {
    val date: Moment
    /** -1 for the month before, 1 for the month after, null for the month of the date. */
    val monthShift: Int?
    val shift: Int get() = (monthShift ?: 0).coerceIn(-1, 1)
    val accountingMonth: YearMonth get() = date.day().yearMonth.plusMonths(shift.toLong())
    /** Something from the month before is there from the first day, and something from the month after is added on the last. */
    val accountingDay: Int get() = when (shift) { 1 -> 1; -1 -> accountingMonth.lengthOfMonth(); else -> date.day().dayOfMonth }
}

@Serializable
data class Jar(
    override val id: ID = newID(), val name: String, val goal: Paise, val monthly: Paise? = null, val upiID: String? = null, val payeeName: String? = null,
    /** Where money for this jar usually comes from. */
    val accountID: ID? = null,
    /** The account this jar's money is kept in. */
    val bankID: ID? = null,
    val color: String = "pine", val createdAt: Moment = Moment.now(),
) : Record

@Serializable
data class JarEntry(
    override val id: ID = newID(), val jarID: ID,
    /** Always positive; `kind` decides the direction. */
    val amount: Paise, val kind: Kind, val date: Moment = Moment.now(), val accountID: ID? = null, val reference: String? = null, val note: String = "",
) : Record {
    @Serializable
    enum class Kind { monthly, custom, withdrawal }
    val signedAmount: Paise get() = if (kind == Kind.withdrawal) -amount else amount
}

@Serializable
data class NamedItem(override val id: ID = newID(), val name: String) : Record

/** One of the user's own accounts, such as "Salary account" at HDFC Bank ending 4821. */
@Serializable
data class Account(override val id: ID = newID(), val title: String, val bank: String, val last4: String? = null, val opening: Paise? = null) : Record {
    val detail: String get() = last4?.let { "$bank, ending $it" } ?: bank

    companion object {
        val commonBanks = listOf(
            "HDFC Bank", "ICICI Bank", "State Bank of India", "Axis Bank", "Kotak Mahindra Bank", "Bank of Baroda",
            "Punjab National Bank", "Canara Bank", "Union Bank of India", "IndusInd Bank", "IDFC FIRST Bank", "Yes Bank",
            "Bank of India", "Indian Bank", "Central Bank of India", "Federal Bank", "RBL Bank", "AU Small Finance Bank",
            "Bandhan Bank", "IDBI Bank", "Indian Overseas Bank", "UCO Bank", "South Indian Bank", "Karnataka Bank",
            "Airtel Payments Bank", "India Post Payments Bank", "Paytm Wallet", "Cash",
        )
    }
}

@Serializable
data class Income(
    override val id: ID = newID(), val amount: Paise, override val date: Moment = Moment.now(), override val monthShift: Int? = null,
    val sourceID: ID? = null, val accountID: ID? = null, val reference: String? = null, val note: String = "",
) : Record, Accounted

@Serializable
data class Expense(
    override val id: ID = newID(), val amount: Paise, override val date: Moment = Moment.now(), override val monthShift: Int? = null,
    val categoryID: ID? = null, val accountID: ID? = null, val reference: String? = null, val note: String = "",
    /** Set when this expense is an EMI payment. */
    val emi: EMILink? = null,
    /** Set when this expense pays a recurring payment. */
    val recurring: RecurringLink? = null,
) : Record, Accounted

/** Money moved between two of the user's own accounts. Neither income nor spending. */
@Serializable
data class Transfer(
    override val id: ID = newID(), val amount: Paise, val date: Moment = Moment.now(), val fromID: ID? = null, val toID: ID? = null,
    val reference: String? = null, val note: String = "",
) : Record

@Serializable
data class EMILink(val loanID: ID, val number: Int)

@Serializable
data class RecurringLink(val recurringID: ID, val number: Int)

@Serializable
data class AppData(
    val jars: List<Jar> = emptyList(), val entries: List<JarEntry> = emptyList(), val expenses: List<Expense> = emptyList(),
    val incomes: List<Income> = emptyList(), val accounts: List<Account> = emptyList(), val incomeSources: List<NamedItem> = emptyList(),
    val categories: List<NamedItem> = emptyList(), val loans: List<Loan> = emptyList(), val recurring: List<Recurring> = emptyList(),
    val transfers: List<Transfer> = emptyList(),
) {
    fun jar(id: ID?) = jars.firstOrNull { it.id == id }
    fun account(id: ID?) = accounts.firstOrNull { it.id == id }
    fun categoryName(id: ID?) = categories.firstOrNull { it.id == id }?.name ?: "Uncategorised"
    fun sourceName(id: ID?) = incomeSources.firstOrNull { it.id == id }?.name ?: "Other income"

    fun entriesFor(jar: ID) = entries.filter { it.jarID == jar }.sortedByDescending { it.date }
    fun saved(jar: ID): Paise = entries.sumOf { if (it.jarID == jar) it.signedAmount else 0 }

    /** Money put in during the given month. Withdrawals don't undo a contribution. */
    fun contributed(jar: ID, month: YearMonth): Paise =
        entries.sumOf { if (it.jarID == jar && it.kind != JarEntry.Kind.withdrawal && it.date.day().yearMonth == month) it.amount else 0 }

    /** The month a jar fills up if only the monthly amount goes in. */
    fun projectedFinish(jar: Jar, today: LocalDate = LocalDate.now()): YearMonth? {
        val monthly = jar.monthly?.takeIf { it > 0 } ?: return null
        val remaining = jar.goal - saved(jar.id)
        if (remaining <= 0) return null
        val months = (remaining + monthly - 1) / monthly
        // This month still counts if its contribution hasn't been made.
        val offset = if (contributed(jar.id, today.yearMonth) >= monthly) months else months - 1
        return if (offset <= 1200) today.yearMonth.plusMonths(offset) else null
    }

    fun deleteJar(id: ID) = copy(jars = jars.filter { it.id != id }, entries = entries.filter { it.jarID != id })

    /** Removes the account but keeps every record that used it. */
    fun deleteAccount(id: ID): AppData {
        fun clear(other: ID?) = other.takeIf { it != id }
        return copy(
            accounts = accounts.filter { it.id != id },
            expenses = expenses.map { it.copy(accountID = clear(it.accountID)) },
            incomes = incomes.map { it.copy(accountID = clear(it.accountID)) },
            entries = entries.map { it.copy(accountID = clear(it.accountID)) },
            jars = jars.map { it.copy(accountID = clear(it.accountID), bankID = clear(it.bankID)) },
            loans = loans.map { it.copy(accountID = clear(it.accountID)) },
            recurring = recurring.map { it.copy(accountID = clear(it.accountID)) },
            transfers = transfers.map { it.copy(fromID = clear(it.fromID), toID = clear(it.toID)) },
        )
    }

    fun deleteIncomeSource(id: ID) = copy(
        incomeSources = incomeSources.filter { it.id != id }, incomes = incomes.map { if (it.sourceID == id) it.copy(sourceID = null) else it })

    fun deleteCategory(id: ID) = copy(
        categories = categories.filter { it.id != id }, expenses = expenses.map { if (it.categoryID == id) it.copy(categoryID = null) else it },
        recurring = recurring.map { if (it.categoryID == id) it.copy(categoryID = null) else it })

    /** Whether changing an entry to this would leave its jar holding less than nothing. */
    fun overdraws(entry: JarEntry): Boolean {
        val now = saved(entry.jarID)
        val after = now - (entries.firstOrNull { it.id == entry.id }?.signedAmount ?: 0) + entry.signedAmount
        return after < 0 && after < now
    }

    companion object {
        fun starter() = AppData(
            categories = listOf("Groceries", "Clothing", "Rent", "Bills", "Travel", "Eating out", "Health").map { NamedItem(name = it) },
            incomeSources = listOf("Salary", "Freelance", "Interest", "Refund", "Gift").map { NamedItem(name = it) })
    }
}

/** Replaces the record with the same ID, or adds it at the end. */
fun <T : Record> List<T>.saving(record: T): List<T> = if (any { it.id == record.id }) map { if (it.id == record.id) record else it } else this + record

/** Adds a name, or finds the existing item if that name is already there. */
fun List<NamedItem>.adding(raw: String): Pair<List<NamedItem>, ID?> {
    val name = raw.trim()
    if (name.isEmpty()) return this to null
    firstOrNull { it.name.equals(name, ignoreCase = true) }?.let { return this to it.id }
    val item = NamedItem(name = name)
    return this + item to item.id
}
