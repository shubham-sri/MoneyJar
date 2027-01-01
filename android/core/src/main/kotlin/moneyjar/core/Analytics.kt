package moneyjar.core

import java.time.YearMonth

data class MonthTotals(val month: YearMonth, val received: Paise, val spent: Paise, val saved: Paise)
data class AmountByName(val id: ID?, val name: String, val amount: Paise)
data class DayTotal(val day: Int, val total: Paise)
data class TotalsTillNow(val opening: Paise, val received: Paise, val spent: Paise, val inJars: Paise) { val left: Paise get() = opening + received - spent - inJars }

fun AppData.expensesIn(month: YearMonth) = expenses.filter { it.accountingMonth == month }
fun AppData.incomesIn(month: YearMonth) = incomes.filter { it.accountingMonth == month }
fun AppData.transfersIn(month: YearMonth) = transfers.filter { it.date.day().yearMonth == month }
/** Money put into jars. Shown in Transactions as self transfers, and counted as saved, never as spent. */
fun AppData.jarTransfersIn(month: YearMonth) = entries.filter { it.kind != JarEntry.Kind.withdrawal && it.date.day().yearMonth == month }

/** The last month worth showing: this one, or the next if something already counts there. */
fun AppData.lastMonth(now: YearMonth = YearMonth.now()): YearMonth =
    now.plusMonths(1).let { next -> if (expenses.any { it.accountingMonth == next } || incomes.any { it.accountingMonth == next }) next else now }

fun AppData.route(entry: JarEntry): String {
    val jar = jar(entry.jarID)
    val name = jar?.name ?: "a jar"
    val to = account(jar?.bankID)?.let { "to ${it.title}, for $name" } ?: "to $name"
    return listOfNotNull(account(entry.accountID)?.let { "from ${it.title}" }, to).joinToString(" ")
}

fun AppData.route(transfer: Transfer) =
    "from ${account(transfer.fromID)?.title ?: "a deleted account"} to ${account(transfer.toID)?.title ?: "a deleted account"}"

/** What the jars kept in this account hold, which is part of its amount in `leftByAccount`. */
fun AppData.inJars(account: ID?): Paise = if (account == null) 0 else jars.sumOf { if (it.bankID == account) saved(it.id) else 0 }

fun AppData.totals(month: YearMonth) = MonthTotals(
    month, incomesIn(month).sumOf { it.amount }, expensesIn(month).sumOf { it.amount }, entries.sumOf { if (it.date.day().yearMonth == month) it.signedAmount else 0 })

fun AppData.totalsTillNow() = TotalsTillNow(
    accounts.sumOf { it.opening ?: 0 }, incomes.sumOf { it.amount }, expenses.sumOf { it.amount }, entries.sumOf { it.signedAmount })

/** What's in each account from everything recorded. A jar's money counts in the account the jar is kept in. Records without an account come last. */
fun AppData.leftByAccount(): List<AmountByName> {
    val known = accounts.map { it.id }.toSet()
    val left = HashMap<ID?, Paise>()
    fun add(amount: Paise, id: ID?) { left.merge(id.takeIf { it in known }, amount) { a, b -> a + b } }
    accounts.forEach { add(it.opening ?: 0, it.id) }
    incomes.forEach { add(it.amount, it.accountID) }
    expenses.forEach { add(-it.amount, it.accountID) }
    entries.forEach { add(-it.signedAmount, it.accountID) }
    transfers.forEach { add(-it.amount, it.fromID); add(it.amount, it.toID) }
    jars.forEach { if (it.bankID in known) add(saved(it.id), it.bankID) }
    val list = accounts.map { AmountByName(it.id, it.title, left[it.id] ?: 0) }
    val other = left[null] ?: 0
    return if (other == 0L) list else list + AmountByName(null, "No account set", other)
}

/** The running total of spending, one point for each day. */
fun AppData.dailyPace(month: YearMonth, lastDay: Int): List<DayTotal> {
    val byDay = expensesIn(month).groupBy { it.accountingDay }
    var running = 0L
    return (1..lastDay).map { day -> running += byDay[day]?.sumOf { it.amount } ?: 0; DayTotal(day, running) }
}

fun AppData.spendingByCategory(month: YearMonth): List<AmountByName> =
    expensesIn(month).groupBy { it.categoryID }.map { (id, list) -> AmountByName(id, categoryName(id), list.sumOf { it.amount }) }
        .sortedWith(compareByDescending<AmountByName> { it.amount }.thenBy { it.name })
