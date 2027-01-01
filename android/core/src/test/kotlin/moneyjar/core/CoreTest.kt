package moneyjar.core

import java.io.File
import java.nio.file.Files
import java.time.LocalDate
import java.time.YearMonth
import kotlin.test.*

private fun day(text: String) = Moment.startOf(LocalDate.parse(text))

class CoreTest {
    private val data = AppData.starter().let { it.copy(jars = listOf(Jar(name = "Goa", goal = 100_00)), expenses = listOf(Expense(amount = 10_00, categoryID = it.categories[0].id))) }
    private fun SyncSnapshot.edit(at: Long, change: AppData.() -> AppData) = applying(data.change(), BASE + at)

    @Test fun money() {
        assertEquals(150000_00, Money.parse("1,50,000")); assertEquals(499_50, Money.parse("₹ 499.5"))
        for (bad in listOf("", "0", "-5", "1.234", "abc")) assertNull(Money.parse(bad), bad)
        assertEquals("₹1,23,45,678.05", Money.exact(12345678_05)); assertEquals("₹999", Money.exact(999_00)); assertEquals("−₹1,000", Money.exact(-1000_00))
        assertEquals("₹1.5L", Money.compact(150000_00)); assertEquals("12.05", Money.plain(12_05)); assertEquals(0, Money.parseOrZero("₹0.0"))
        assertEquals("upi://pay?pa=a.b@okhdfc&pn=Asha%20%26%20Co&am=5.00&cu=INR&tn=Goa%20trip", UPI.link("a.b@okhdfc", "Asha & Co", 5_00, "Goa trip!"))
        assertEquals(1050, Loan.parseRate("10.5%")); assertEquals("10.5", Loan.formatRate(1050)); assertEquals("10", Loan.formatRate(1000)); assertEquals("0", Loan.formatRate(0))
        assertTrue(PINRule.isWeak("654321") && PINRule.isWeak("111111") && !PINRule.isWeak("274913"))
    }

    @Test fun swiftNumbers() {
        for ((value, text) in listOf(757382400.0 to "757382400", 789.25 to "789.25", 820454400.123456 to "820454400.123456", 0.1 to "0.1", -5.5 to "-5.5", 0.0 to "0"))
            assertEquals(text, SwiftJson.number(value))
    }

    @Test fun laterEditWinsWhicheverSideMerges() {
        val start = SyncSnapshot(data)
        val mac = start.edit(10) { copy(jars = jars.map { it.copy(name = "Older") }) }.edit(30) { copy(expenses = expenses + Expense(amount = 5_00)) }
        val phone = start.edit(5) { copy(incomes = incomes + Income(amount = 7_00)) }.edit(20) { copy(jars = jars.map { it.copy(name = "Newer") }) }
        val a = mac.merged(phone, BASE + 40); val b = phone.merged(mac, BASE + 40)
        assertEquals("Newer", a.data.jars[0].name)
        assertEquals(2 to 1, a.data.expenses.size to a.data.incomes.size)
        assertContentEquals(a.digest, b.digest)
    }

    @Test fun deletionsTravel() {
        val start = SyncSnapshot(data)
        val mac = start.edit(10) { deleteJar(jars[0].id) }
        val phone = start.edit(11) { copy(entries = entries + JarEntry(jarID = jars[0].id, amount = 1_00, kind = JarEntry.Kind.custom)) }
        assertTrue(phone.merged(mac, BASE + 20).data.let { it.jars.isEmpty() && it.entries.isEmpty() })
    }

    @Test fun separateStartsShareTheirCategories() {
        fun fresh(at: Long) = SyncSnapshot(AppData.starter()).edit(at) { copy(expenses = listOf(Expense(amount = at, categoryID = categories[0].id))) }
        val mac = fresh(1); val phone = fresh(2)
        val merged = mac.merged(phone, BASE + 3)
        assertEquals(AppData.starter().categories.map { it.name }, merged.data.categories.map { it.name })
        // Something is filed under the old category while the answer is on its way.
        val after = phone.edit(4) { copy(expenses = expenses + Expense(amount = 3, categoryID = categories[0].id)) }.merged(merged, BASE + 5)
        assertEquals(3, after.data.expenses.count { after.data.categoryName(it.categoryID) == "Groceries" })
    }

    @Test fun paidOnBothKeepsOneLink() {
        val loan = Loan(provider = "Bank", principal = 1200_00, rate = 0, tenure = 12, startDate = day("2026-01-10"), dueDay = 5)
        val start = SyncSnapshot(data).edit(1) { copy(loans = listOf(loan)) }
        fun pay(at: Long) = start.edit(at) { payEMI(nextEMI(loan)!!, 100_00, day("2026-02-05"), null, null) }
        val merged = pay(2).merged(pay(3), BASE + 4).data
        assertEquals(1 to 3, merged.expenses.count { it.emi != null } to merged.expenses.size)
        assertEquals(2, merged.nextEMI(loan)?.instalment?.number)
        assertEquals(1, merged.categories.count { it.name == "EMI" })
    }

    @Test fun recurringKeepsTheLastDayOfTheMonth() {
        var d = AppData().saveRecurring(null, "Rent", 100_00, Recurring.Every.month, LocalDate.parse("2026-01-31"), 1, null, null)
        assertEquals(listOf("2026-02-28", "2026-03-31"), listOf(2, 3).map { d.recurring[0].dueDate(it).toString() })
        d = d.payRecurring(d.nextDue(d.recurring[0]), 90_00, day("2026-01-31"), null, null)
        d = d.skipRecurring(d.nextDue(d.recurring[0]))
        assertEquals(3, d.nextDue(d.recurring[0]).number)
        d = d.saveRecurring(d.nextDue(d.recurring[0]), "Rent", 100_00, Recurring.Every.week, LocalDate.parse("2026-04-02"), null, null, null)
        assertEquals("2026-04-09", d.recurring[0].dueDate(4).toString())
        assertTrue(d.recurring[0].skipped.isEmpty())
    }

    @Test fun salaryCountsInTheNextMonth() {
        val d = AppData(incomes = listOf(Income(amount = 5, date = day("2026-01-31"), monthShift = 1)))
        assertEquals(0 to 5L, d.incomesIn(YearMonth.of(2026, 1)).size to d.totals(YearMonth.of(2026, 2)).received)
    }

    @Test fun vault() {
        val path = File(Files.createTempDirectory("vault").toFile(), "data.vault")
        val device = DeviceKey { it.reversedArray() }
        val contents = VaultContents(data)
        val session = VaultSession.create(path, "274913", contents, device)
        assertFalse(path.readText().contains("Goa"))
        assertEquals(contents, VaultSession.open(path, "274913", device).second)
        assertFailsWith<VaultError.WrongPIN> { VaultSession.open(path, "274914", device) }
        // The right PIN on another phone.
        assertFailsWith<VaultError.WrongPIN> { VaultSession.open(path, "274913") { it } }
        session.changePIN("274913", "918273")
        session.save(contents.copy(data = AppData()))
        assertEquals(AppData(), VaultSession.open(path, "918273", device).second.data)
        path.writeText("{}")
        assertFailsWith<VaultError.Damaged> { VaultSession.open(path, "918273", device) }
    }

    @Test fun limiter() {
        var limiter = AttemptLimiter()
        repeat(4) { limiter = limiter.failed(0) }
        assertEquals(0, limiter.secondsLeft(0))
        assertEquals(listOf(30, 60), (1..2).map { limiter = limiter.failed(0); limiter.secondsLeft(0) })
    }

    @Test fun connectionCodes() {
        val key = "A".repeat(43)
        val link = PairingLink.parse(" moneyjar://pair?v=1&k=$key&t=tok-_en&s=MoneyJar-AB12&h=192.168.1.4,10.0.0.2&p=51827&n=Asha's%20Mac%20%26%20a+b ")
        assertEquals("Asha's Mac & a+b", link.macName)
        assertEquals(listOf("192.168.1.4", "10.0.0.2") to 51827, link.address.hosts to link.address.port)
        for (bad in listOf("", "upi://pay?pa=a@b", "moneyjar://pair?v=1", "moneyjar://pair?v=1&k=AAAA&t=x&s=y&p=1", "moneyjar://pair?v=1&k=%ZZ", "https://example.com"))
            assertFailsWith<SyncError.BadCode>(bad) { PairingLink.parse(bad) }
        assertFailsWith<SyncError.NewerVersion> { PairingLink.parse("moneyjar://pair?v=2") }
    }

    private companion object { const val BASE = 1_800_000_000_000 }
}
