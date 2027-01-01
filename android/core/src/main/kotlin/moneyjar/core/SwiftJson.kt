package moneyjar.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode

/** Writes JSON byte for byte as Swift's JSONEncoder does with sorted keys. The Mac compares digests of it, so the two must not differ. */
object SwiftJson {
    val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }

    fun <T> encode(serializer: KSerializer<T>, value: T): ByteArray = write(json.encodeToJsonElement(serializer, value))
    fun <T> decode(serializer: KSerializer<T>, bytes: ByteArray): T = json.decodeFromString(serializer, bytes.decodeToString())
    fun write(element: JsonElement): ByteArray = StringBuilder().also { append(it, element) }.toString().encodeToByteArray()

    private fun append(out: StringBuilder, element: JsonElement) {
        when (element) {
            is JsonObject -> {
                out.append('{')
                element.entries.sortedBy { it.key }.forEachIndexed { i, (key, value) ->
                    if (i > 0) out.append(',')
                    string(out, key)
                    out.append(':')
                    append(out, value)
                }
                out.append('}')
            }
            is JsonArray -> {
                out.append('[')
                element.forEachIndexed { i, value -> if (i > 0) out.append(','); append(out, value) }
                out.append(']')
            }
            JsonNull -> out.append("null")
            is JsonPrimitive -> when {
                element.isString -> string(out, element.content)
                element.content.any { it == '.' || it == 'E' || it == 'e' } && element.content != "true" && element.content != "false" ->
                    out.append(number(element.content.toDouble()))
                else -> out.append(element.content)
            }
        }
    }

    /** The fewest digits that give back the same number, without a trailing ".0". */
    fun number(value: Double): String {
        require(value.isFinite())
        if (value == 0.0) return if (1 / value < 0) "-0" else "0"
        val exact = BigDecimal(value)
        val short = (1..17).firstNotNullOf { digits -> exact.round(MathContext(digits, RoundingMode.HALF_EVEN)).takeIf { it.toDouble() == value } }
        return short.stripTrailingZeros().toPlainString()
    }

    private fun string(out: StringBuilder, text: String) {
        out.append('"')
        for (c in text) when (c) {
            '"' -> out.append("\\\"")
            '\\' -> out.append("\\\\")
            '/' -> out.append("\\/")
            '\b' -> out.append("\\b")
            '\u000C' -> out.append("\\f")
            '\n' -> out.append("\\n")
            '\r' -> out.append("\\r")
            '\t' -> out.append("\\t")
            else -> if (c < ' ') out.append("\\u%04x".format(c.code)) else out.append(c)
        }
        out.append('"')
    }
}
