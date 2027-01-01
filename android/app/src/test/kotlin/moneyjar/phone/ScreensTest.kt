package moneyjar.phone

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import kotlinx.coroutines.MainScope
import moneyjar.core.*
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.nio.file.Files
import java.time.LocalDate

/** Uses the app as a person would. The camera, fingerprint and hardware keys need a real phone, so stand-ins take their place. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [36], qualifiers = "w411dp-h891dp-420dpi", application = android.app.Application::class)
class ScreensTest {
    @get:Rule val rule = createAndroidComposeRule<androidx.activity.ComponentActivity>()
    private val nav = Nav()
    private val folder = Files.createTempDirectory("moneyjar").toFile()
    private fun newStore() = Store(folder, { it.reversedArray() }, object : LocalNetwork {}, "Test phone", MainScope()) { reminders.schedule(it) }
    private val reminders by lazy { Reminders(RuntimeEnvironment.getApplication()) }
    private lateinit var store: Store
    private var active by mutableStateOf(true)

    private fun start() {
        store = newStore()
        rule.setContent {
            CompositionLocalProvider(LocalGate provides object : Gate {
                override val biometricsAvailable = false
                override fun reveal() = nav.form { RevealForm() }
                override fun unlock() {}
                override fun setBiometrics(on: Boolean) {}
                override fun askForReminders() {}
                override fun withLocalNetwork(then: () -> Unit) = then()
            }) { Root(store, nav, reminders, active) }
        }
        type("PIN, at least 6 digits", "274913")
        type("Type it again", "274913")
        tap("Create PIN")
        waitFor("Let's set up MoneyJar")
    }

    private fun type(label: String, text: String) = rule.onNode(hasSetTextAction() and (hasContentDescription(label) or hasText(label))).performTextReplacement(text)
    private fun tap(text: String) { rule.onAllNodes((hasText(text) or hasContentDescription(text)) and hasClickAction()).onLast().run { try { performScrollTo() } catch (_: AssertionError) {}; performClick() }; rule.waitForIdle() }
    private fun waitFor(text: String) = rule.waitUntil(20_000) { rule.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty() }
    private fun sees(text: String) = assertTrue("No “$text”", rule.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty())
    private fun noSign(text: String) = assertTrue("“$text” is still there", rule.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isEmpty())

    private fun picture(name: String) {
        val to = System.getProperty("moneyjar.shots").orEmpty().ifEmpty { return }
        rule.waitForIdle()
        rule.runOnUiThread {
            val view = rule.activity.window.decorView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            File(to, "android").mkdirs()
            File(to, "android/$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 90, it) }
        }
    }

    @Test fun addsHidesAndLocks() {
        start()
        picture("1-new")
        tap("Settings"); tap("Accounts"); tap("New account")
        type("Title", "Salary account"); type("Bank", "HDFC Bank"); type("Opening balance", "10,000")
        tap("Add")
        sees("₹10,000 left")
        tap("Overview"); tap("Add"); tap("Add income")
        type("Amount in rupees", "80000"); type("Note", "January pay")
        tap("Add")
        tap("Add"); tap("Add expense")
        type("Amount in rupees", "1234.50")
        tap("Category"); tap("New…"); type("New category", "Books")
        picture("2-form")
        tap("Add")
        assertEquals("Books", store.data.categoryName(store.data.expenses.single().categoryID))
        sees("₹88,765.50")

        tap("Jars"); tap("New jar")
        type("Name", "Goa trip"); type("Goal", "50000"); tap("Make")
        tap("Goa trip"); tap("Put money"); type("Amount in rupees", "20000"); tap("Record")
        sees("₹20,000")
        picture("3-jar")
        tap("Take out")
        type("Amount in rupees", "20001"); sees("This jar only has ₹20,000.")
        tap("Cancel")

        tap("Payments"); tap("Add a payment")
        type("Amount in rupees", "28000"); type("For", "Rent"); tap("Add")
        tap("Mark paid"); tap("Save")
        assertEquals(2, store.data.nextDue(store.data.recurring[0]).number)
        tap("Add"); tap("New EMI")
        type("Loan amount", "60000"); type("Provider", "Bajaj"); type("Interest, % a year", "14"); type("Months", "12")
        picture("4-emi-form")
        tap("Add")
        assertEquals(12, store.data.loans.single().schedule().size)

        // Hidden amounts give nothing away, and come back with the PIN.
        tap("Overview"); tap("Hide amounts")
        noSign("₹88"); noSign("28,000")
        picture("5-hidden")
        tap("Show amounts"); type("PIN", "000000"); tap("Show"); waitFor("That PIN didn't match.")
        type("PIN", "274913"); tap("Show"); waitFor("₹40,765.50")

        // Only the right PIN opens it, and everything is still there.
        rule.runOnUiThread { lock(store, nav) }
        waitFor("MoneyJar is locked")
        picture("6-locked")
        assertEquals(AppData(), store.data)
        assertFalse(File(folder, "data.vault").readText().contains("Goa trip"))
        type("PIN", "111111"); tap("Unlock"); waitFor("That PIN didn't match.")
        type("PIN", "274913"); tap("Unlock"); waitFor("Left over")
        assertEquals("Goa trip", store.data.jars.single().name)
        assertFalse(store.revealed)

        // From the icon's menu, while an open form waits its turn.
        rule.runOnUiThread { nav.form { TransferForm(null) }; nav.pending = { TransactionForm(isIncome = true) } }
        sees("Self transfer"); noSign("Add income")
        tap("Cancel"); sees("Add income")
    }

    @Test fun connectsToTheMac() {
        val lines = System.getenv("MONEYJAR_MAC_2")?.lines()
        assumeTrue(lines != null)
        val values = lines!!.associate { it.substringBefore(' ') to it.substringAfter(' ') }
        start()
        rule.runOnUiThread { store.update { copy(expenses = expenses + Expense(amount = 777_00, note = "From the phone")) } }
        rule.runOnUiThread { nav.form { ConnectForm() } }
        sees("Point this camera at the code."); picture("7-scan")
        tap("Cancel")
        rule.runOnUiThread { nav.form { ConnectForm(PairingLink.parse(values.getValue("LINK"))) } }
        sees("Test Mac & more")
        type("Password or key", "wrong"); tap("Connect and sync"); waitFor("4 tries left")
        picture("7-connect")
        type("Password or key", values.getValue("SECRET").lowercase()); tap("Connect and sync")
        waitFor("Synced at")
        assertEquals(2, store.data.jars.size)
        assertTrue(store.data.expenses.any { it.note == "From the phone" })
        picture("8-overview-top")
        for ((i, card) in listOf("Left in each account", "EMIs", "Spending pace", "Where it went", "Biggest expenses").withIndex()) {
            rule.onAllNodesWithText(card)[0].performScrollTo(); picture("9-overview-$i")
        }
        // The Mac hides one of the two EMIs here. Totals still count it.
        assertEquals(2 to 1, store.data.loans.size to store.shown.loans.size)
        tap("Payments"); noSign("SBI"); picture("10-payments")
        tap("Phone"); sees("Schedule"); picture("11-loan")
        tap("Transactions"); picture("12-transactions")
        type("Search this month", "From the phone"); sees("₹777")
        tap("Settings"); sees("Some EMIs are hidden"); picture("13-settings")

        // A change here reaches the Mac: a fresh sync finds nothing left to send.
        rule.runOnUiThread { store.update { copy(transfers = transfers + Transfer(amount = 5, fromID = accounts[0].id, toID = accounts[1].id)) } }
        val stampsBefore = store.contents.sync.stamps.size
        rule.runOnUiThread { store.sync() }
        rule.waitUntil(20_000) { store.syncStatus is SyncStatus.Synced }
        assertEquals(stampsBefore, store.contents.sync.stamps.size)
        tap("Disconnect"); tap("Disconnect")
        sees("Connect to your Mac")
        assertEquals(2, store.data.jars.size)
    }

    @Test @Config(qualifiers = "w360dp-h640dp-night-xhdpi")
    fun darkOnASmallPhone() {
        start()
        rule.runOnUiThread {
            store.update {
                copy(accounts = listOf(Account(title = "A very long account title that goes on", bank = "State Bank of India", opening = 98_76_54_321_00)),
                     jars = listOf(Jar(name = "Goa", goal = 100_00, color = "marigold"), Jar(name = "Laptop for work and travel", goal = 90_000_00, color = "sky")),
                     recurring = listOf(Recurring(name = "Cook", amount = 6_000_00, firstDue = Moment.startOf(LocalDate.now()), remindDays = 0)))
            }
        }
        picture("14-dark")
        tap("Jars"); picture("15-dark-jars")
    }

    @Test fun remindersLeaveOutDetails() {
        start()
        val due = LocalDate.now().plusDays(5)
        rule.runOnUiThread { store.update { saveRecurring(null, "Secret rent", 9_999_00, Recurring.Every.month, due, 1, null, null) } }
        val saved = RuntimeEnvironment.getApplication().getSharedPreferences("reminders", 0)
        assertTrue(saved.getString("next", "")!!.contains("A payment is due on"))
        assertFalse(saved.getString("next", "")!!.let { "Secret" in it || "9,999" in it })
        val count = org.json.JSONArray(saved.getString("next", "")).length()
        reminders.showDue(Moment.startOf(due).epochMillis)
        assertEquals(count - 1, org.json.JSONArray(saved.getString("next", "")).length())
        val app = RuntimeEnvironment.getApplication()
        val next = org.robolectric.Shadows.shadowOf(app.getSystemService(android.app.AlarmManager::class.java)).scheduledAlarms
        assertEquals(1, next.size)
    }
}
