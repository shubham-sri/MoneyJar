package moneyjar.core

import org.junit.jupiter.api.Assumptions.assumeTrue
import java.time.YearMonth
import kotlin.test.*

/** Syncs with the Mac's real code, which Sources/MacCheck runs. Skipped unless started by scripts/check-android.sh. */
class MacTest {
    private val client = SyncClient(object : LocalNetwork {})

    @Test fun syncsWithTheMac() {
        val lines = System.getenv("MONEYJAR_MAC")?.lines()
        assumeTrue(lines != null)
        val values = lines!!.associate { it.substringBefore(' ') to it.substringAfter(' ') }
        val link = PairingLink.parse(values.getValue("LINK"))
        val secret = values.getValue("SECRET")
        val device = newID()
        assertEquals(4, assertFailsWith<SyncError.WrongSecret> { client.pair(link, "nope", device, "Test phone") }.triesLeft)
        val wrongMac = link.copy(address = link.address.copy(publicKey = "CQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="))
        assertFailsWith<SyncError> { client.pair(wrongMac, secret, device, "Test phone") }
        val mac = client.pair(link, secret, device, "Test phone")
        assertEquals("Test Mac & more", mac.name)
        assertFailsWith<SyncError.ExpiredCode> { client.pair(link, secret, device, "Test phone") }
        assertFailsWith<SyncError.NotConnected> { client.sync(SyncSnapshot(AppData()), mac, newID()) }
        assertFailsWith<SyncError> { client.sync(SyncSnapshot(AppData()), mac.copy(key = link.address.publicKey), device) }

        // A phone that was already in use.
        var phone = SyncSnapshot(AppData.starter()).let { s -> s.applying(s.data.copy(
            expenses = listOf(Expense(amount = 777_05, categoryID = s.data.categories[0].id, note = "Chai / \"समोसा\" 🫖 \\ tab\t\u0001")))) }
        phone = phone.exchange(mac, device)
        assertEquals(1, phone.data.categories.count { it.name == "Groceries" })
        assertTrue(phone.data.jars.isNotEmpty() && phone.data.expenses.any { it.amount == 777_05L })

        // The Mac worked these out from the same records.
        val expected = lines.filter { it.startsWith("FIGURE ") }.map { it.removePrefix("FIGURE ") }
        assertTrue(expected.size > 50)
        assertEquals(expected.joinToString("\n"), figures(phone.data, Moment(values.getValue("NOW").toDouble())).joinToString("\n"))

        // Every kind of record, changed here and sent back.
        phone = phone.applying(phone.data.run {
            val paid = payEMI(nextEMI(loans[0])!!, 4_321_00, Moment.now(), accounts[0].id, "AB12")
            paid.payRecurring(paid.nextDue(paid.recurring[0]), 5_00, Moment.now(), null, null).run {
                copy(jars = jars + Jar(name = "Phone jar", goal = 9_00, bankID = accounts[0].id), entries = entries.drop(1) + JarEntry(jarID = jars[0].id, amount = 1, kind = JarEntry.Kind.withdrawal),
                     incomes = incomes + Income(amount = 3, monthShift = -1), transfers = transfers + Transfer(amount = 4, fromID = accounts[0].id, toID = accounts[1].id),
                     loans = loans.map { it.copy(customEMI = null) }).deleteCategory(categories[2].id)
            }
        })
        phone.exchange(mac, device)
    }

    /** Syncs, then checks that the Mac sees no difference, which needs both digests to match byte for byte. */
    private fun SyncSnapshot.exchange(mac: SyncPeer, device: ID): SyncSnapshot {
        val answer = client.sync(this, mac, device)
        val result = merged(assertNotNull(answer.snapshot))
        assertEquals(1, answer.hidden.loans.size)
        assertContentEquals(answer.snapshot.digest, result.digest)
        assertNull(client.sync(result, mac, device).snapshot)
        return result
    }

    /** The same lines, in the same order, as `figures` in Sources/MacCheck/main.swift. */
    private fun figures(full: AppData, now: Moment): List<String> {
        // Without what this phone added.
        val d = full.copy(expenses = full.expenses.filter { it.amount != 777_05L })
        val today = now.day()
        return buildList {
            d.totalsTillNow().run { add("till now $opening $received $spent $inJars $left") }
            d.leftByAccount().forEach { add("left ${it.name} ${it.amount} ${d.inJars(it.id)}") }
            for (back in 0L..3L) {
                val month = YearMonth.from(today).minusMonths(back)
                d.totals(month).run { add("month $received $spent $saved") }
                d.spendingByCategory(month).forEach { add("category ${it.name} ${it.amount}") }
                add("pace " + d.dailyPace(month, 31).joinToString(" ") { it.total.toString() })
                d.emisDue(month).forEach { add("emi ${it.id} ${it.due} ${it.instalment.principal} ${it.instalment.interest} ${it.isPaid}") }
                d.recurringDue(month).forEach { add("recurring ${it.id} ${it.due} ${it.amount} ${it.isPaid}") }
            }
            d.loans.forEach { add("loan ${it.title} ${it.calculatedEMI} ${d.outstanding(it)} ${d.nextEMI(it)?.instalment?.number}") }
            d.jars.forEach { add("jar ${d.saved(it.id)} ${d.projectedFinish(it, today)}") }
            d.emisNeedingAttention(today).forEach { add("late ${it.id}") }
            d.recurringNeedingAttention(today).forEach { add("late ${it.id}") }
            d.paymentReminders(now).forEach { add("remind ${it.id} ${it.fireAt.epochMillis} ${it.amount} ${it.isEMI}") }
        }
    }
}
