package moneyjar.phone

import androidx.annotation.DrawableRes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.unit.dp
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale

/** The same colours as Theme.swift. */
@Immutable
class Colors(
    val page: Color, val card: Color, val line: Color, val pill: Color, val well: Color, val sidebar: Color, val accent: Color, val accentFill: Color, val left: Color,
    val spent: Color, val saved: Color, val principal: Color, val interest: Color, val text: Color, val quiet: Color, val jars: Map<String, Color>,
) {
    val marigold = Color(0xFFEDAE3B)
    fun jar(name: String) = jars[name] ?: jars.values.first()
}

private val light = Colors(
    Color(0xFFF1F4F2), Color(0xFFFFFFFF), Color(0xFFDFE6E2), Color(0xFFDFE6E2), Color(0xFFF1F4F2), Color(0xFF0E3B34), Color(0xFF0E6655), Color(0xFF0E5A4D), Color(0xFFC9D3CE),
    Color(0xFFD4552E), Color(0xFF5B63C9), Color(0xFF2F7FC1), Color(0xFFB9770E), Color(0xFF17211E), Color(0xFF5A6863),
    mapOf("pine" to Color(0xFF127A68), "marigold" to Color(0xFFE09414), "brick" to Color(0xFFBD4A38), "sky" to Color(0xFF297DBF), "plum" to Color(0xFF824582), "moss" to Color(0xFF6B852E)))
private val dark = Colors(
    Color(0xFF121817), Color(0xFF1C2422), Color(0xFF303B38), Color(0xFF3A4744), Color(0xFF28322F), Color(0xFF0B211D), Color(0xFF55BFA9), Color(0xFF1C7A69), Color(0xFF4A5753),
    Color(0xFFDE6A42), Color(0xFF7C86E8), Color(0xFF4A93D4), Color(0xFFC48A24), Color(0xFFEAF0ED), Color(0xFF9DABA6),
    mapOf("pine" to Color(0xFF38A892), "marigold" to Color(0xFFEDAB38), "brick" to Color(0xFFDB6B57), "sky" to Color(0xFF59A6E6), "plum" to Color(0xFFB378B3), "moss" to Color(0xFF99B354)))

private val LocalColors = staticCompositionLocalOf { light }
val colors: Colors @Composable get() = LocalColors.current

@Composable
fun MoneyJarTheme(isDark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val c = if (isDark) dark else light
    val scheme = (if (isDark) darkColorScheme() else lightColorScheme()).copy(
        primary = c.accent, onPrimary = if (isDark) Color(0xFF06231D) else Color.White, primaryContainer = c.accentFill, onPrimaryContainer = Color.White,
        secondaryContainer = c.pill, onSecondaryContainer = c.text, background = c.page, onBackground = c.text, surface = c.page, onSurface = c.text,
        onSurfaceVariant = c.quiet, surfaceContainer = c.card, surfaceContainerLow = c.card, surfaceContainerHigh = c.card, surfaceContainerHighest = c.well,
        surfaceTint = Color.Transparent, outline = c.quiet, outlineVariant = c.line, error = c.spent)
    CompositionLocalProvider(LocalColors provides c) { MaterialTheme(colorScheme = scheme, content = content) }
}

private fun format(pattern: String) = DateTimeFormatter.ofPattern(pattern, Locale.getDefault())
val LocalDate.short: String get() = format("d MMM yyyy").format(this)
val LocalDate.long: String get() = format("d MMMM yyyy").format(this)
val LocalDate.dayAndMonth: String get() = format("d MMMM").format(this)
val LocalDate.weekday: String get() = format("EEEE, d MMMM").format(this)
val YearMonth.name: String get() = month.getDisplayName(TextStyle.FULL_STANDALONE, Locale.getDefault())
val YearMonth.nameAndYear: String get() = "$name $year"

@DrawableRes
fun categoryIcon(name: String): Int {
    val n = name.lowercase()
    fun has(vararg words: String) = words.any { it in n }
    return when {
        has("grocer", "vegetable", "kirana") -> R.drawable.ic_shopping_cart
        has("cloth", "fashion", "shoe") -> R.drawable.ic_checkroom
        has("rent", "house", "home", "maint") -> R.drawable.ic_home
        has("bill", "electric", "recharge", "internet", "phone") -> R.drawable.ic_bolt
        has("travel", "flight", "trip") -> R.drawable.ic_flight
        has("petrol", "fuel", "cab", "car", "transport") -> R.drawable.ic_directions_car
        has("eat", "food", "restaurant", "dining") -> R.drawable.ic_restaurant
        has("health", "medic", "doctor", "pharma") -> R.drawable.ic_medical_services
        has("school", "educ", "book", "course") -> R.drawable.ic_menu_book
        has("movie", "entertain", "fun", "subscription") -> R.drawable.ic_movie
        has("gift") -> R.drawable.ic_redeem
        has("emi", "loan", "insur") -> R.drawable.ic_account_balance
        has("pet") -> R.drawable.ic_pets
        has("kid", "child", "baby") -> R.drawable.ic_child_care
        else -> R.drawable.ic_sell
    }
}

private fun glass(w: Float, h: Float) = Path().apply {
    moveTo(.20f * w, .12f * h); lineTo(.20f * w, .17f * h)
    cubicTo(.20f * w, .24f * h, .03f * w, .22f * h, .03f * w, .34f * h); lineTo(.03f * w, .87f * h)
    quadraticTo(.03f * w, .99f * h, .17f * w, .99f * h); lineTo(.83f * w, .99f * h)
    quadraticTo(.97f * w, .99f * h, .97f * w, .87f * h); lineTo(.97f * w, .34f * h)
    cubicTo(.97f * w, .22f * h, .80f * w, .24f * h, .80f * w, .17f * h); lineTo(.80f * w, .12f * h); close()
}

/** A Mac and a phone with the same jar in both, as on the Mac. */
@Composable
fun ConnectPicture(modifier: Modifier = Modifier) {
    val line = colors.accent
    val screen = RoundedCornerShape(topStart = 9.dp, topEnd = 9.dp, bottomStart = 2.dp, bottomEnd = 2.dp); val phone = RoundedCornerShape(11.dp)
    Row(modifier, Arrangement.spacedBy(12.dp), Alignment.Bottom) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.size(124.dp, 78.dp).background(colors.card, screen).border(2.5.dp, line, screen), Alignment.Center) { JarPicture(.55f, colors.marigold, Modifier.height(48.dp)) }
            Box(Modifier.size(150.dp, 6.dp).background(line, CircleShape))
        }
        Row(Modifier.size(52.dp, 84.dp), Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) { repeat(4) { Box(Modifier.size(5.dp).background(line, CircleShape)) } }
        Box(Modifier.size(48.dp, 88.dp).background(colors.card, phone).border(2.5.dp, line, phone), Alignment.Center) { JarPicture(.55f, colors.marigold, Modifier.height(36.dp)) }
    }
}

/** A jar filled up to `level`, from 0 to 1. Only a picture: the text beside it says the same. */
@Composable
fun JarPicture(level: Float, color: Color, modifier: Modifier = Modifier) {
    val card = colors.card
    Canvas(modifier.aspectRatio(.78f)) {
        val w = size.width; val h = size.height; val glass = glass(w, h)
        drawPath(glass, card.copy(alpha = .7f))
        if (level > 0) clipPath(glass) {
            val top = h * (.96f - .76f * level.coerceAtMost(1f)); val wave = h * .036f
            drawPath(Path().apply { moveTo(0f, top); cubicTo(w * .35f, top - wave, w * .65f, top + wave, w, top); lineTo(w, h); lineTo(0f, h); close() }, color)
        }
        drawPath(glass, color.copy(alpha = .6f), style = Stroke(maxOf(1.5f * density, w * .02f)))
        drawRoundRect(Color.White.copy(alpha = .32f), Offset(w * .12f, h * .42f), Size(w * .055f, h * .36f), CornerRadius(w * .03f))
        drawRoundRect(color, Offset(w * .14f, 0f), Size(w * .72f, h * .11f), CornerRadius(h * .025f))
        drawRect(Color.Black.copy(alpha = .14f), Offset(w * .14f, h * .07f), Size(w * .72f, maxOf(density, h * .012f)))
    }
}
