package moneyjar.core

import java.net.URLEncoder
import java.util.Locale
import kotlin.math.abs

object Money {
    /** While true, `format`, `compact` and `percent` give dots, the same for every amount. The app points this at its own state. */
    var isHidden: () -> Boolean = { false }

    private val amountPattern = Regex("^([0-9]{1,10})(?:\\.([0-9]{0,2}))?$")

    /** Parses "1,50,000", "₹ 499.50" and so on. Returns null for anything that isn't a positive amount. */
    fun parse(text: String): Paise? {
        val match = amountPattern.find(text.filter { !it.isWhitespace() && it != ',' && it != '₹' }) ?: return null
        return (match.groupValues[1].toLong() * 100 + match.groupValues[2].padEnd(2, '0').toLong()).takeIf { it > 0 }
    }

    /** For an optional amount: nothing typed, or zero, is 0. */
    fun parseOrZero(text: String): Paise? = if (text.all { it.isWhitespace() || it in "₹0." }) 0 else parse(text)

    fun format(amount: Paise): String = if (isHidden()) "₹••••" else exact(amount)
    /** A share worked out from amounts, which would give them away. */
    fun percent(value: Long): String = if (isHidden()) "••%" else "$value%"

    /** Indian digit grouping: ₹1,50,000. Paise appear only when there are some. Shows the amount even while amounts are hidden. */
    fun exact(amount: Paise): String {
        val value = abs(amount)
        val digits = (value / 100).toString()
        val head = digits.dropLast(3)
        val grouped = if (head.isEmpty()) digits else head.reversed().chunked(2).joinToString(",").reversed() + "," + digits.takeLast(3)
        val paise = value % 100
        return (if (amount < 0) "−₹" else "₹") + grouped + if (paise > 0) "." + paise.toString().padStart(2, '0') else ""
    }

    /** Short form for chart axes: ₹950, ₹12K, ₹1.5L, ₹2Cr. */
    fun compact(amount: Paise): String {
        if (isHidden()) return "₹••"
        val rupees = abs(amount) / 100.0
        val (value, unit) = when { rupees >= 1e7 -> rupees / 1e7 to "Cr"; rupees >= 1e5 -> rupees / 1e5 to "L"; rupees >= 1e3 -> rupees / 1e3 to "K"; else -> rupees to "" }
        return (if (amount < 0) "−₹" else "₹") + String.format(Locale.ROOT, "%.1f", value).removeSuffix(".0") + unit
    }

    /** Plain digits for text fields and UPI links. */
    fun plain(amount: Paise, alwaysDecimals: Boolean = false): String =
        if (amount % 100 == 0L && !alwaysDecimals) "${amount / 100}" else "${amount / 100}.${(amount % 100).toString().padStart(2, '0')}"
}

private fun Char.isPlain() = this in 'a'..'z' || this in 'A'..'Z' || this in '0'..'9'

/** The last four characters of a UTR or transaction ID. */
object Reference {
    fun clean(text: String) = text.filter { it.isPlain() }.takeLast(4).uppercase(Locale.ROOT)
    fun isFine(text: String) = text.isEmpty() || clean(text).length == 4
}

object UPI {
    private val idPattern = Regex("^[A-Za-z0-9._\\-]{2,256}@[A-Za-z][A-Za-z0-9.\\-]{1,64}$")
    fun isValidID(id: String) = idPattern.matches(id)

    /** The standard UPI deep link that every UPI app reads. */
    fun link(id: String, payee: String, amount: Paise, note: String): String {
        fun encode(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20").replace("*", "%2A")
        // Some UPI apps reject punctuation in the note.
        val safeNote = note.filter { it.isPlain() || it == ' ' }.take(40)
        return "upi://pay?pa=$id&pn=${encode(payee)}&am=${Money.plain(amount, true)}&cu=INR" + if (safeNote.isBlank()) "" else "&tn=${encode(safeNote)}"
    }
}

object PINRule {
    fun isValid(pin: String) = pin.length in 6..12 && pin.all { it in '0'..'9' }
    fun isWeak(pin: String) = pin.zipWithNext { a, b -> b - a }.toSet().let { it.size == 1 && it.first() in -1..1 }
    fun problem(pin: String, again: String): String? = when {
        pin.isEmpty() -> null
        !isValid(pin) -> "Use 6 to 12 digits."
        isWeak(pin) -> "That's too easy to guess. Avoid runs like 123456 or 111111."
        again.isNotEmpty() && again != pin -> "The two PINs don't match."
        else -> null
    }
}
