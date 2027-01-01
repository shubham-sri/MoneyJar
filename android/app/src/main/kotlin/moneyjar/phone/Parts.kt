package moneyjar.phone

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import moneyjar.core.*
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

@Composable
fun Glyph(@DrawableRes icon: Int, label: String? = null, modifier: Modifier = Modifier, tint: Color = LocalContentColor.current) =
    Icon(painterResource(icon), label, modifier, tint)

@Composable
fun IconAction(@DrawableRes icon: Int, label: String, enabled: Boolean = true, onClick: () -> Unit) = IconButton(onClick, enabled = enabled) { Glyph(icon, label) }

private val hiddenPart = Regex("(?<=₹)•+|•+(?=%)")

/** Text that may contain amounts. While amounts are hidden, `Money` gives dots and this shows a soft pill, the same length for every amount. */
@Composable
fun AmountText(text: String, modifier: Modifier = Modifier, color: Color = Color.Unspecified, style: TextStyle = LocalTextStyle.current, weight: FontWeight? = null, maxLines: Int = Int.MAX_VALUE) {
    val tabular = style.copy(fontFeatureSettings = "tnum")
    if (!text.contains('•') || !hiddenPart.containsMatchIn(text)) { Text(text, modifier, color, style = tabular, fontWeight = weight, maxLines = maxLines, overflow = TextOverflow.Ellipsis); return }
    val pill = colors.pill
    val shown = buildAnnotatedString {
        var from = 0
        for (match in hiddenPart.findAll(text)) { append(text.substring(from, match.range.first)); appendInlineContent("pill", "••"); from = match.range.last + 1 }
        append(text.substring(from))
    }
    val spoken = text.replace(hiddenPart, " hidden ").replace("₹ hidden", "hidden amount")
    Text(shown, modifier.semantics { contentDescription = spoken }, color, style = tabular, fontWeight = weight, maxLines = maxLines, inlineContent = mapOf(
        "pill" to InlineTextContent(Placeholder(2.2.em, .8.em, PlaceholderVerticalAlign.TextCenter)) { Box(Modifier.fillMaxSize().padding(horizontal = 1.dp).background(pill, CircleShape)) }))
}

// Pages

/** One page: a title bar, then content that scrolls. Pulling down syncs. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PageFrame(title: String, onBack: (() -> Unit)? = null, hasAmounts: Boolean = true, actions: @Composable RowScope.() -> Unit = {}, content: @Composable ColumnScope.() -> Unit) {
    val store = LocalStore.current; val gate = LocalGate.current
    Scaffold(
        containerColor = colors.page, contentWindowInsets = WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal),
        topBar = {
            TopAppBar({ Text(title, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                      navigationIcon = { onBack?.let { IconAction(R.drawable.ic_arrow_back, "Back", onClick = it) } },
                      actions = {
                          if (hasAmounts) IconAction(if (store.revealed) R.drawable.ic_visibility else R.drawable.ic_visibility_off, if (store.revealed) "Hide amounts" else "Show amounts") {
                              if (store.revealed) store.hide() else gate.reveal()
                          }
                          actions()
                      },
                      colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.page, scrolledContainerColor = colors.page))
        }) { padding ->
        val column: @Composable () -> Unit = {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).imePadding().padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
                   verticalArrangement = Arrangement.spacedBy(14.dp), content = content)
        }
        // Turning this only while a pull is on, as syncing happens every few seconds anyway.
        var pulling by remember { mutableStateOf(false) }
        LaunchedEffect(pulling) { if (pulling) { store.sync().join(); pulling = false } }
        if (store.mac == null) Box(Modifier.padding(padding)) { column() }
        else PullToRefreshBox(pulling, { pulling = true }, Modifier.padding(padding)) { column() }
    }
}

@Composable
fun Card(title: String? = null, detail: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().background(colors.card, RoundedCornerShape(14.dp)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        if (title != null) Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            detail?.let { Quiet(it) }
        }
        content()
    }
}

/** Smaller text in a softer colour, which may contain amounts. */
@Composable
fun Quiet(text: String, modifier: Modifier = Modifier, color: Color = colors.quiet, maxLines: Int = Int.MAX_VALUE) =
    AmountText(text, modifier, color, MaterialTheme.typography.bodyMedium, maxLines = maxLines)

/** A list of rows on a card, with an optional heading above and a note below. */
@Composable
fun Section(title: String? = null, note: String? = null, noteIsProblem: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        title?.let { Text(it, Modifier.padding(horizontal = 16.dp).semantics { heading() }, colors.quiet, style = MaterialTheme.typography.titleSmall) }
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(colors.card).padding(vertical = 4.dp), content = content)
        if (!note.isNullOrEmpty()) AmountText(note, Modifier.padding(horizontal = 16.dp), if (noteIsProblem) colors.spent else colors.quiet, MaterialTheme.typography.bodySmall)
    }
}

@Composable
fun Row48(modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) =
    Row(modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically, content)

@Composable
fun Divider() = HorizontalDivider(color = colors.line)

@Composable
fun Empty(text: String) = Row48 { Text(text, color = colors.quiet) }

@Composable
fun ValueRow(label: String, value: String) = Row48 { Text(label, Modifier.weight(1f)); AmountText(value, color = colors.quiet) }

@Composable
fun LinkRow(label: String, onClick: () -> Unit) =
    Row48(Modifier.clickable(role = Role.Button, onClick = onClick)) { Text(label, Modifier.weight(1f)); Glyph(R.drawable.ic_chevron_right, tint = colors.quiet) }

@Composable
fun ActionRow(label: String, enabled: Boolean = true, danger: Boolean = false, onClick: () -> Unit) =
    Row48(Modifier.clickable(enabled, role = Role.Button, onClick = onClick)) { Text(label, color = if (!enabled) colors.quiet else if (danger) colors.spent else colors.accent) }

@Composable
fun SwitchRow(label: String, on: Boolean, onChange: (Boolean) -> Unit) =
    Row48(Modifier.clickable(role = Role.Switch) { onChange(!on) }) { Text(label, Modifier.weight(1f)); Switch(on, null) }

@Composable
fun MoneyRow(@DrawableRes icon: Int, title: String, detail: String, amount: Paise, isIncome: Boolean = false, onClick: () -> Unit) {
    Row48(Modifier.clickable(role = Role.Button, onClick = onClick)) {
        Box(Modifier.size(36.dp).background(colors.well, RoundedCornerShape(9.dp)), Alignment.Center) { Glyph(icon, modifier = Modifier.size(20.dp), tint = if (isIncome) colors.accent else colors.text) }
        Column(Modifier.weight(1f)) {
            Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (detail.isNotEmpty()) Text(detail, color = colors.quiet, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        AmountText((if (isIncome) "+" else "") + Money.format(amount), color = if (isIncome) colors.accent else colors.text, weight = FontWeight.SemiBold, maxLines = 1)
    }
}

@Composable
fun ConfirmDialog(title: String, text: String, confirm: String, onDismiss: () -> Unit, onConfirm: () -> Unit) = AlertDialog(
    onDismiss, { TextButton({ onDismiss(); onConfirm() }) { Text(confirm, color = colors.spent) } }, dismissButton = { TextButton(onDismiss) { Text("Cancel") } },
    title = { Text(title) }, text = { Text(text) })

// Forms

/** A form over the whole screen: close on the left, the action on the right. `onConfirm` returns whether to close it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FormFrame(title: String, confirm: String?, enabled: Boolean = true, onConfirm: () -> Boolean = { true }, content: @Composable ColumnScope.() -> Unit) {
    val nav = LocalNav.current
    Scaffold(
        containerColor = colors.page, contentWindowInsets = WindowInsets.safeDrawing,
        topBar = {
            TopAppBar({ Text(title, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                      navigationIcon = { IconAction(R.drawable.ic_close, "Cancel") { nav.closeForm() } },
                      actions = { confirm?.let { TextButton({ if (onConfirm()) nav.closeForm() }, enabled = enabled) { Text(it, fontWeight = FontWeight.SemiBold) } } },
                      colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.page, scrolledContainerColor = colors.page))
        }) { padding ->
        Column(Modifier.padding(padding).consumeWindowInsets(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
               verticalArrangement = Arrangement.spacedBy(16.dp), content = content)
    }
}

enum class Typing(val options: KeyboardOptions) {
    Words(KeyboardOptions(capitalization = KeyboardCapitalization.Sentences)),
    Amount(KeyboardOptions(keyboardType = KeyboardType.Decimal)), Digits(KeyboardOptions(keyboardType = KeyboardType.Number)),
    /** For UPI IDs, references and codes. */
    Plain(KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false)),
    PIN(KeyboardOptions(keyboardType = KeyboardType.NumberPassword)), Password(KeyboardOptions(keyboardType = KeyboardType.Password))
}

@Composable
private fun Input(value: String, onChange: (String) -> Unit, label: String, hint: String, typing: Typing, modifier: Modifier, style: TextStyle, enabled: Boolean) = BasicTextField(
    value, onChange, modifier.semantics { contentDescription = label }, enabled, textStyle = style, singleLine = true, keyboardOptions = typing.options,
    cursorBrush = SolidColor(colors.accent), visualTransformation = if (typing == Typing.PIN || typing == Typing.Password) PasswordVisualTransformation() else VisualTransformation.None,
    decorationBox = { field ->
        Box(contentAlignment = if (style.textAlign == TextAlign.End) Alignment.CenterEnd else Alignment.CenterStart) {
            if (value.isEmpty()) Text(hint, Modifier.clearAndSetSemantics {}, style = style.copy(color = colors.quiet), maxLines = 1, overflow = TextOverflow.Ellipsis)
            field()
        }
    })

/** Shows a pill in place of an amount that was already in the form when it opened. Amounts typed since then stay visible. */
@Composable
private fun Masked(value: String, modifier: Modifier, field: @Composable () -> Unit) {
    val store = LocalStore.current; val gate = LocalGate.current
    val filled = remember { value.isNotEmpty() }
    if (!filled || store.revealed) field() else Row(
        modifier.heightIn(min = 36.dp).clickable(role = Role.Button) { gate.reveal() }.semantics { contentDescription = "Amount hidden. Show your amounts" },
        Arrangement.spacedBy(8.dp, Alignment.End), Alignment.CenterVertically) {
        Box(Modifier.size(64.dp, 18.dp).background(colors.pill, CircleShape))
        Glyph(R.drawable.ic_visibility_off, modifier = Modifier.size(18.dp), tint = colors.quiet)
    }
}

/** A label with the value typed beside it. Without `hint` as a separate label, the hint fills the row. */
@Composable
fun FieldRow(label: String, value: String, hint: String = "", typing: Typing = Typing.Words, isMoney: Boolean = false, trailing: (@Composable () -> Unit)? = null, enabled: Boolean = true, onChange: (String) -> Unit) = Row48 {
    Text(label)
    val style = MaterialTheme.typography.bodyLarge.copy(color = colors.text, textAlign = TextAlign.End)
    val field: @Composable () -> Unit = { Input(value, onChange, label, hint, typing, Modifier.weight(1f).heightIn(min = 24.dp), style, enabled) }
    if (isMoney) Masked(value, Modifier.weight(1f), field) else field()
    trailing?.invoke()
}

@Composable
fun AmountField(value: String, onChange: (String) -> Unit) {
    val style = TextStyle(fontSize = 36.sp, fontWeight = FontWeight.SemiBold, color = colors.text)
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
        Text("₹", style = style, color = colors.quiet)
        Masked(value, Modifier) { Input(value, onChange, "Amount in rupees", "0", Typing.Amount, Modifier.weight(1f), style, true) }
    }
}

@Composable
fun ReferenceRow(value: String, onChange: (String) -> Unit) = FieldRow("Reference", value, "Last 4 of UTR", Typing.Plain) { onChange(Reference.clean(it)) }

@Composable
fun <T> PickerRow(label: String, options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row48(Modifier.clickable(role = Role.DropdownList) { open = true }) {
        Text(label)
        Box(Modifier.weight(1f), Alignment.CenterEnd) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                AmountText(options.firstOrNull { it.first == selected }?.second ?: "Not set", Modifier.weight(1f, fill = false), colors.accent, maxLines = 1)
                Glyph(R.drawable.ic_arrow_drop_down, tint = colors.accent)
            }
            DropdownMenu(open, { open = false }, containerColor = colors.card) {
                for ((value, title) in options) DropdownMenuItem({ AmountText(title, weight = if (value == selected) FontWeight.SemiBold else null) }, { open = false; onSelect(value) })
            }
        }
    }
}

/** A button that fills in one of a few suggestions. */
@Composable
fun ChooseMenu(names: List<String>, onChoose: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        TextButton({ open = true }, contentPadding = PaddingValues(horizontal = 8.dp)) { Text("Choose") }
        DropdownMenu(open, { open = false }, containerColor = colors.card) { for (name in names) DropdownMenuItem({ Text(name) }, { open = false; onChoose(name) }) }
    }
}

@Composable
fun AccountRow(label: String, selected: ID?, onSelect: (ID?) -> Unit) =
    PickerRow(label, listOf<Pair<ID?, String>>(null to "Not set") + LocalStore.current.data.accounts.map { it.id to it.title }, selected, onSelect)

private const val NEW = "new"

/** Choose a name from a list, or type a new one. A new name is added when the form is saved. */
@Composable
fun NameRows(label: String, items: List<NamedItem>, selected: ID?, newName: String, onSelect: (ID?) -> Unit, onName: (String) -> Unit) {
    var adding by remember { mutableStateOf(false) }
    PickerRow(label, listOf<Pair<ID?, String>>(null to "Not set") + items.map { it.id to it.name } + (NEW to "New…"), if (adding) NEW else selected) {
        adding = it == NEW
        onName("")
        onSelect(it.takeIf { it != NEW })
    }
    if (adding) FieldRow("New ${label.lowercase()}", newName, "Name", onChange = onName)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DateRow(label: String, date: LocalDate, earliest: LocalDate? = null, latest: LocalDate? = LocalDate.now(), onPick: (LocalDate) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row48(Modifier.clickable(role = Role.Button) { open = true }) { Text(label, Modifier.weight(1f)); Text(date.short, color = colors.accent) }
    if (!open) return
    fun LocalDate.millis() = atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    val state = rememberDatePickerState(date.millis(), selectableDates = object : SelectableDates {
        override fun isSelectableDate(utcTimeMillis: Long) = (earliest == null || utcTimeMillis >= earliest.millis()) && (latest == null || utcTimeMillis <= latest.millis())
    })
    DatePickerDialog({ open = false }, {
        TextButton({ open = false; state.selectedDateMillis?.let { onPick(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) } }) { Text("OK") }
    }, dismissButton = { TextButton({ open = false }) { Text("Cancel") } }) { DatePicker(state) }
}
