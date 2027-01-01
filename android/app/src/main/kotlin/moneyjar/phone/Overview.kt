package moneyjar.phone

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import moneyjar.core.*
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.roundToInt

/** The same cards, figures and order as the iPhone's Overview. */
@Composable
fun OverviewScreen() {
    val store = LocalStore.current; val nav = LocalNav.current; val d = store.data
    var month by remember { mutableStateOf(YearMonth.now()) }
    PageFrame("Overview", actions = { AddMenu() }) {
        if (store.mac == null) Card("Use the data on your Mac") {
            Text("Connect to MoneyJar on your Mac to keep both the same.", color = colors.quiet)
            Button({ nav.form { ConnectForm() } }) { Text("Connect to your Mac") }
        } else SyncLine()
        if (d.expenses.isEmpty() && d.incomes.isEmpty() && d.entries.isEmpty() && d.loans.isEmpty() && d.recurring.isEmpty()) Card("Let's set up MoneyJar") {
            Text("Add your salary to see what's left each month, or make a jar for something you're saving towards.", color = colors.quiet)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton({ nav.form { TransactionForm(isIncome = true) } }) { Text("Add income") }
                OutlinedButton({ nav.form { JarForm(null) } }) { Text("New jar") }
            }
        } else {
            MonthBar(month) { month = it }
            MoneyFlowCard(month)
            if (d.accounts.isNotEmpty()) AccountsCard()
            if (store.shown.loans.isNotEmpty()) EMIsCard(month)
            if (d.recurring.isNotEmpty()) RecurringCard(month)
            PaceCard(month)
            CategoriesCard(month)
            JarsCard()
            BiggestCard(month)
        }
    }
}

@Composable
fun AddMenu() {
    val nav = LocalNav.current
    var open by remember { mutableStateOf(false) }
    Box {
        IconAction(R.drawable.ic_add, "Add") { open = true }
        DropdownMenu(open, { open = false }, containerColor = colors.card) {
            DropdownMenuItem({ Text("Add expense") }, { open = false; nav.form { TransactionForm(isIncome = false) } })
            DropdownMenuItem({ Text("Add income") }, { open = false; nav.form { TransactionForm(isIncome = true) } })
            DropdownMenuItem({ Text("Self transfer") }, { open = false; nav.form { TransferForm(null) } })
        }
    }
}

@Composable
fun MonthBar(month: YearMonth, onChange: (YearMonth) -> Unit) = Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
    IconAction(R.drawable.ic_chevron_left, "Previous month") { onChange(month.minusMonths(1)) }
    Text(month.nameAndYear, fontWeight = FontWeight.SemiBold)
    IconAction(R.drawable.ic_chevron_right, "Next month", month < LocalStore.current.data.lastMonth()) { onChange(month.plusMonths(1)) }
}

@Composable
fun SyncLine(modifier: Modifier = Modifier) {
    val store = LocalStore.current
    Row(modifier.fillMaxWidth().padding(horizontal = 4.dp), Arrangement.spacedBy(8.dp)) {
        val (icon, tint, text) = when (val status = store.syncStatus) {
            SyncStatus.Idle, SyncStatus.Syncing -> Triple(R.drawable.ic_sync, colors.quiet, "Syncing with ${store.mac?.name ?: "your Mac"}…")
            is SyncStatus.Synced -> Triple(R.drawable.ic_check_circle, colors.accent, "Synced at ${DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).format(Instant.ofEpochMilli(status.at).atZone(ZoneId.systemDefault()))}")
            is SyncStatus.Failed -> Triple(R.drawable.ic_wifi_off, colors.interest, status.why)
        }
        Glyph(icon, modifier = Modifier.size(18.dp), tint = tint)
        Text(text, color = colors.quiet, style = MaterialTheme.typography.bodySmall)
    }
}

/** Everything received till now, and how it split between spending, jars and what's left. The chosen month is summed up below. */
@Composable
private fun MoneyFlowCard(month: YearMonth) {
    val nav = LocalNav.current; val d = LocalStore.current.data
    val t = d.totalsTillNow(); val m = d.totals(month)
    val had = t.opening + t.received; val hasIncome = had > 0
    Card {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(if (!hasIncome) "Spent till now" else if (t.left >= 0) "Left over" else "Over by", color = colors.quiet)
            AmountText(Money.format(if (hasIncome) abs(t.left) else t.spent), style = LocalTextStyle.current.copy(fontSize = 36.sp, lineHeight = 42.sp), weight = FontWeight.Bold, maxLines = 1)
            if (hasIncome) Quiet(if (t.left >= 0) "You've spent ${Money.percent(t.spent * 100 / had)} of what you ${if (t.opening > 0) "had" else "received"}" else "More went out than came in")
            else TextButton({ nav.form { TransactionForm(isIncome = true) } }, contentPadding = PaddingValues(0.dp)) { Text("Add what you received to see what's left") }
        }
        Bar(18.dp, listOf(colors.spent to t.spent, colors.saved to t.inJars, colors.left to t.left))
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (t.opening > 0) Legend("Opening balance", t.opening, Color.Transparent)
            Legend("Received till now", t.received, Color.Transparent)
            Legend("Spent till now", t.spent, colors.spent)
            Legend("In jars now", t.inJars, colors.saved)
            Legend("Left over", t.left, colors.left)
        }
        Divider()
        Quiet("In ${month.name}: received ${Money.format(m.received)}, spent ${Money.format(m.spent)}, " +
                  if (m.saved < 0) "took ${Money.format(-m.saved)} from jars." else "put ${Money.format(m.saved)} in jars.")
    }
}

/** Parts of a whole, side by side. */
@Composable
private fun Bar(height: androidx.compose.ui.unit.Dp, parts: List<Pair<Color, Paise>>) = Row(Modifier.fillMaxWidth().height(height).clip(RoundedCornerShape(5.dp)).background(colors.well), Arrangement.spacedBy(2.dp)) {
    val total = parts.sumOf { it.second.coerceAtLeast(0) }.coerceAtLeast(1)
    for ((color, amount) in parts) if (amount > 0) Box(Modifier.weight((amount.toFloat() / total).coerceAtLeast(.008f)).fillMaxHeight().background(color))
}

@Composable
private fun Legend(name: String, amount: Paise?, color: Color) = Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
    Box(Modifier.size(12.dp).background(color, RoundedCornerShape(3.dp)))
    Text(name, Modifier.weight(1f))
    AmountText(amount?.let(Money::format) ?: "–", weight = FontWeight.Medium)
}

@Composable
private fun AccountsCard() {
    val d = LocalStore.current.data
    Card("Left in each account", "From everything you've recorded till now, including jars kept there. If one doesn't match your bank, set its opening balance in Settings, Accounts.") {
        for (item in d.leftByAccount()) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(item.name, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val held = d.inJars(item.id)
                if (held > 0) Quiet("includes ${Money.format(held)} in jars")
            }
            AmountText(Money.format(item.amount), color = if (item.amount < 0) colors.spent else colors.text, weight = FontWeight.Medium)
        }
    }
}

private fun dueSummary(month: YearMonth, total: Paise, left: Paise, none: Boolean) =
    if (none) "Nothing due in ${month.name}." else "${Money.format(total)} due in ${month.name}, " + if (left == 0L) "all paid." else "${Money.format(left)} left to pay."

@Composable
private fun EMIsCard(month: YearMonth) {
    val store = LocalStore.current; val nav = LocalNav.current
    val due = store.shown.emisDue(month)
    // Late ones from earlier months, and early next-month ones already inside the reminder window.
    val extra = if (month == YearMonth.now()) store.shown.emisNeedingAttention().filter { it.due.yearMonth != month } else emptyList()
    Card("EMIs", dueSummary(month, due.sumOf { it.instalment.amount }, due.sumOf { if (it.isPaid) 0 else it.instalment.amount }, due.isEmpty())) {
        if (due.isNotEmpty()) {
            val principal = due.sumOf { it.instalment.principal }; val interest = due.sumOf { it.instalment.interest }
            Bar(10.dp, listOf(colors.principal to principal, colors.interest to interest))
            Legend("Principal", principal, colors.principal)
            Legend("Interest", interest, colors.interest)
        }
        for (emi in (extra + due).sortedBy { it.due }) {
            Divider()
            DueRow(emi.loan.title, emi, emi.instalment.amount, { nav.open(Page.OfLoan(emi.loan.id)) }) { nav.form { PayEMIForm(emi) } }
        }
    }
}

/** What's due in the chosen month, plus anything late from before. */
@Composable
private fun RecurringCard(month: YearMonth) {
    val d = LocalStore.current.data; val nav = LocalNav.current
    val due = d.recurringDue(month)
    val extra = if (month == YearMonth.now()) d.recurringNeedingAttention().filter { it.due.yearMonth != month } else emptyList()
    Card("Recurring payments", dueSummary(month, due.sumOf { it.amount }, due.sumOf { if (it.isPaid) 0 else it.amount }, due.isEmpty())) {
        for (item in (extra + due).sortedBy { it.due }) {
            Divider()
            DueRow(item.recurring.name, item, item.amount, { nav.form { RecurringForm(d.nextDue(item.recurring)) } }) { nav.form { PayRecurringForm(item) } }
        }
    }
}

val DueItem.dueText: String get() = when (val days = daysLeft()) {
    0 -> "Due today"; 1 -> "Due tomorrow"; -1 -> "1 day late"
    else -> if (days > 1) "Due ${due.dayAndMonth}" else "${-days} days late"
}

@Composable
fun DueRow(title: String, item: DueItem, amount: Paise, onOpen: () -> Unit, onPay: () -> Unit) = Row(verticalAlignment = Alignment.CenterVertically) {
    Row(Modifier.weight(1f).heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onOpen), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(if (item.isPaid) "Paid" else item.dueText, color = if (item.isPaid) colors.accent else if (item.status() == DueStatus.Overdue) colors.spent else colors.quiet,
                 style = MaterialTheme.typography.bodySmall)
        }
        AmountText(Money.format(amount), weight = FontWeight.SemiBold)
    }
    if (!item.isPaid) TextButton(onPay, Modifier.padding(start = 4.dp), contentPadding = PaddingValues(horizontal = 8.dp)) { Text("Mark paid") }
}

/** Running total through the month, against the month before. */
@Composable
private fun PaceCard(month: YearMonth) {
    val store = LocalStore.current; val d = store.data
    val previous = month.minusMonths(1); val isCurrent = month == YearMonth.now()
    val lastDay = if (isCurrent) LocalDate.now().dayOfMonth else month.lengthOfMonth()
    val now = d.dailyPace(month, lastDay); val before = d.dailyPace(previous, previous.lengthOfMonth())
    var touched by remember(month) { mutableStateOf<Int?>(null) }
    val day = touched ?: lastDay
    val beforeByNow = before[minOf(lastDay, before.size) - 1].total; val gap = (now.lastOrNull()?.total ?: 0) - beforeByNow
    Card("Spending pace", when {
        beforeByNow == 0L -> "Nothing to compare with yet from ${previous.name}."
        gap == 0L -> "The same as ${previous.name}."
        else -> "${Money.format(abs(gap))} ${if (gap > 0) "more" else "less"} than ${if (isCurrent) "by this day " else ""}in ${previous.name}."
    }) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Quiet("By day $day")
            Legend(month.name, now.getOrNull(day - 1)?.total, colors.spent)
            Legend(previous.name, before[minOf(day, before.size) - 1].total, colors.quiet)
        }
        val measurer = rememberTextMeasurer(); val c = colors
        val labels = MaterialTheme.typography.labelSmall.copy(color = c.quiet)
        val peak = maxOf(now.lastOrNull()?.total ?: 0, before.last().total, 100_00)
        val step = niceStep(peak / 3.0); val top = ceil(peak / step) * step
        val hidden = Money.isHidden()
        val inset = 46.dp
        fun Modifier.choosing() = pointerInput(month) {
            fun pick(x: Float) { touched = (1 + (x - inset.toPx()) / (size.width - inset.toPx() - 8.dp.toPx()) * 30).roundToInt().coerceIn(1, 31) }
            detectHorizontalDragGestures(onDragStart = { pick(it.x) }, onDragEnd = { touched = null }, onDragCancel = { touched = null }) { change, _ -> pick(change.position.x) }
        }
        Canvas(Modifier.fillMaxWidth().height(200.dp).choosing().semantics { contentDescription = "Running total of spending in ${month.name} compared with ${previous.name}" }) {
            val left = inset.toPx(); val bottom = size.height - 20.dp.toPx(); val width = size.width - left - 8.dp.toPx()
            fun x(day: Int) = left + width * (day - 1) / 30f
            fun y(total: Double) = (bottom - (bottom - 8.dp.toPx()) * (total / top)).toFloat()
            var level = 0.0
            while (level <= top + 1) {
                drawLine(c.line, Offset(left, y(level)), Offset(size.width, y(level)), 1.dp.toPx())
                val text = measurer.measure(if (hidden) "₹" else Money.compact(level.toLong()), labels)
                val pill = if (hidden) 20.dp.toPx() else 0f
                val start = left - 6.dp.toPx() - pill - text.size.width
                drawText(text, topLeft = Offset(start, y(level) - text.size.height / 2))
                if (hidden) drawRoundRect(c.pill, Offset(left - 6.dp.toPx() - pill, y(level) - 5.dp.toPx()), Size(pill, 10.dp.toPx()), CornerRadius(5.dp.toPx()))
                level += step
            }
            for (mark in listOf(1, 8, 15, 22, 29)) measurer.measure("$mark", labels).let { drawText(it, topLeft = Offset(x(mark) - it.size.width / 2, bottom + 5.dp.toPx())) }
            fun line(points: List<DayTotal>) = Path().apply { points.forEachIndexed { i, p -> if (i == 0) moveTo(x(p.day), y(p.total.toDouble())) else lineTo(x(p.day), y(p.total.toDouble())) } }
            val stroke = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
            drawPath(line(before), c.quiet.copy(alpha = .6f), style = stroke)
            if (now.isNotEmpty()) {
                drawPath(line(now).apply { lineTo(x(now.last().day), bottom); lineTo(x(1), bottom); close() }, c.spent.copy(alpha = .1f))
                drawPath(line(now), c.spent, style = stroke)
            }
            if (touched != null) drawLine(c.quiet.copy(alpha = .5f), Offset(x(day), 0f), Offset(x(day), bottom), 1.dp.toPx())
            now.getOrNull(day - 1)?.let { Offset(x(day), y(it.total.toDouble())) }?.let { drawCircle(c.card, 7.dp.toPx(), it); drawCircle(c.spent, 4.5.dp.toPx(), it) }
        }
    }
}

/** 1, 2 or 5 times a power of ten, in paise. */
private fun niceStep(rough: Double): Double {
    val power = 10.0.pow(floor(log10(rough)))
    return power * listOf(1.0, 2.0, 5.0, 10.0).first { it * power >= rough }
}

@Composable
private fun CategoriesCard(month: YearMonth) {
    val nav = LocalNav.current; val all = LocalStore.current.data.spendingByCategory(month)
    var showAll by remember { mutableStateOf(false) }
    Card("Where it went") {
        if (all.isEmpty()) Text("No spending in ${month.name}.", color = colors.quiet)
        for (item in if (showAll) all else all.take(5)) Column(Modifier.clickable(role = Role.Button) { nav.open(Page.OfCategory(item.id, month)) }.padding(vertical = 4.dp), Arrangement.spacedBy(6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Glyph(categoryIcon(item.name), modifier = Modifier.size(20.dp), tint = colors.quiet)
                Text(item.name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                AmountText(Money.format(item.amount), weight = FontWeight.Medium)
            }
            Box(Modifier.fillMaxWidth((item.amount.toFloat() / all[0].amount.coerceAtLeast(1)).coerceIn(.01f, 1f)).height(8.dp).background(colors.spent, RoundedCornerShape(topEnd = 4.dp, bottomEnd = 4.dp)))
        }
        if (all.size > 5) TextButton({ showAll = !showAll }) { Text(if (showAll) "Show fewer" else "See all ${all.size} categories") }
    }
}

@Composable
private fun JarsCard() {
    val nav = LocalNav.current; val d = LocalStore.current.data
    Card("Jars") {
        if (d.jars.isEmpty()) {
            Text("Make a jar for something you're saving towards.", color = colors.quiet)
            OutlinedButton({ nav.form { JarForm(null) } }) { Text("New jar") }
        }
        for (pair in d.jars.take(4).chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            for (jar in pair) Column(Modifier.weight(1f).clip(RoundedCornerShape(10.dp)).clickable(role = Role.Button) { nav.open(Page.OfJar(jar.id)) }.padding(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                JarPicture(d.level(jar), colors.jar(jar.color), Modifier.height(104.dp))
                Spacer(Modifier.height(8.dp))
                Text(jar.name, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Quiet("${Money.percent(d.saved(jar.id).coerceAtLeast(0) * 100 / jar.goal.coerceAtLeast(1))} full")
            }
            if (pair.size == 1) Spacer(Modifier.weight(1f))
        }
    }
}

fun AppData.level(jar: Jar) = saved(jar.id).coerceAtLeast(0).toFloat() / jar.goal.coerceAtLeast(1)

@Composable
private fun BiggestCard(month: YearMonth) {
    val store = LocalStore.current; val nav = LocalNav.current
    val top = store.listed(store.data.expensesIn(month)).sortedByDescending { it.amount }.take(4)
    Card("Biggest expenses") {
        if (top.isEmpty()) Text(if (store.hidden.isEmpty) "Nothing recorded this month." else "Nothing to show this month.", color = colors.quiet)
        for (e in top) Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(role = Role.Button) { nav.form { TransactionForm(expense = e) } }, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(e.note.ifEmpty { store.data.categoryName(e.categoryID) }, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Quiet(e.date.day().dayAndMonth)
            }
            AmountText(Money.format(e.amount), weight = FontWeight.Medium)
        }
    }
}

/** One category's expenses in a month. */
@Composable
fun CategoryScreen(id: ID?, month: YearMonth) {
    val store = LocalStore.current; val nav = LocalNav.current
    val name = store.data.categoryName(id)
    val list = store.listed(store.data.expensesIn(month)).filter { it.categoryID == id }.sortedByDescending { it.date }
    PageFrame(name, nav::back) {
        Section(month.nameAndYear) {
            if (list.isEmpty()) Empty(if (store.hidden.isEmpty) "Nothing recorded." else "Nothing to show.")
            for (e in list) MoneyRow(categoryIcon(name), e.note.ifEmpty { name }, e.date.day().short, e.amount) { nav.form { TransactionForm(expense = e) } }
        }
    }
}
