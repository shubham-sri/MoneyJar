package moneyjar.phone

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import moneyjar.core.PINRule

@Composable
private fun LockPage(content: @Composable ColumnScope.() -> Unit) = Box(Modifier.fillMaxSize().background(colors.sidebar), Alignment.TopCenter) {
    CompositionLocalProvider(LocalContentColor provides Color.White) {
        Column(Modifier.widthIn(max = 460.dp).fillMaxSize().verticalScroll(rememberScrollState()).safeDrawingPadding().padding(start = 28.dp, end = 28.dp, top = 48.dp, bottom = 28.dp),
               Arrangement.spacedBy(18.dp), Alignment.CenterHorizontally) {
            JarPicture(.55f, colors.marigold, Modifier.height(116.dp))
            content()
        }
    }
}

@Composable
private fun PINField(label: String, value: String, enabled: Boolean = true, onChange: (String) -> Unit) {
    val soft = Color.White.copy(alpha = .7f); val fill = Color.White.copy(alpha = .12f)
    TextField(value, { onChange(it.filter { c -> c in '0'..'9' }) }, Modifier.fillMaxWidth(), enabled, label = { Text(label) }, singleLine = true,
              visualTransformation = PasswordVisualTransformation(), keyboardOptions = Typing.PIN.options, shape = RoundedCornerShape(11.dp),
              colors = TextFieldDefaults.colors(
                  focusedTextColor = Color.White, unfocusedTextColor = Color.White, disabledTextColor = soft, cursorColor = colors.marigold, focusedLabelColor = soft, unfocusedLabelColor = soft,
                  disabledLabelColor = soft, focusedContainerColor = fill, unfocusedContainerColor = fill, disabledContainerColor = fill,
                  focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, disabledIndicatorColor = Color.Transparent))
}

@Composable
private fun WideButton(title: String, enabled: Boolean, onClick: () -> Unit) = Button(
    onClick, Modifier.fillMaxWidth().height(50.dp), enabled, RoundedCornerShape(11.dp),
    ButtonDefaults.buttonColors(colors.marigold, Color(0xFF0E3B34), colors.marigold.copy(alpha = .45f), Color(0xFF0E3B34))) { Text(title, fontWeight = FontWeight.SemiBold) }

@Composable
fun SetupScreen() {
    val store = LocalStore.current; val gate = LocalGate.current; val scope = rememberCoroutineScope()
    var pin by remember { mutableStateOf("") }
    var again by remember { mutableStateOf("") }
    var biometrics by remember { mutableStateOf(gate.biometricsAvailable) }
    var busy by remember { mutableStateOf(false) }
    LockPage {
        Text("Create a PIN", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold)
        Text("It encrypts everything in MoneyJar on this phone. It can be different from the PIN on your Mac.", color = Color.White.copy(alpha = .75f), textAlign = TextAlign.Center)
        PINField("PIN, at least 6 digits", pin) { pin = it }
        PINField("Type it again", again) { again = it }
        PINRule.problem(pin, again)?.let { Text(it, color = colors.marigold) }
        if (gate.biometricsAvailable) Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Also unlock with fingerprint or face", Modifier.weight(1f))
            Switch(biometrics, { biometrics = it })
        }
        WideButton(if (busy) "Creating…" else "Create PIN", PINRule.isValid(pin) && !PINRule.isWeak(pin) && pin == again && !busy) {
            busy = true
            scope.launch { store.setUp(pin) { if (biometrics) gate.setBiometrics(true) }; busy = false }
        }
    }
}

@Composable
fun LockScreen(active: Boolean) {
    val store = LocalStore.current; val gate = LocalGate.current; val scope = rememberCoroutineScope()
    var pin by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var askStartOver by remember { mutableStateOf(false) }
    val canUseBiometrics = remember { gate.biometricsAvailable && store.biometricIV != null }
    val wait = secondsToWait()
    LaunchedEffect(active) { if (active && canUseBiometrics) gate.unlock() }
    LockPage {
        Text("MoneyJar is locked", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold)
        PINField("PIN", pin, !busy && wait == 0) { pin = it }
        (if (wait > 0) "Too many tries. Try again in $wait seconds." else message)?.let { Text(it, color = colors.marigold, textAlign = TextAlign.Center) }
        WideButton(if (busy) "Unlocking…" else "Unlock", pin.isNotEmpty() && !busy && wait == 0) {
            busy = true
            scope.launch { message = store.unlock(pin); pin = ""; busy = false }
        }
        if (canUseBiometrics) TextButton(gate::unlock) { Text("Use fingerprint or face", color = Color.White) }
        TextButton({ askStartOver = true }) { Text("Forgot your PIN?", color = Color.White.copy(alpha = .75f)) }
    }
    if (askStartOver) ConfirmDialog("Start over with a new PIN?", "A PIN can't be recovered. Starting over gives you an empty MoneyJar, which you can fill again by connecting to your Mac. Anything not synced yet can't be read without the old PIN.",
                                    "Start over", { askStartOver = false }, store::startOver)
}

/** Counts down while there have been too many wrong PINs. */
@Composable
private fun secondsToWait(): Int {
    val limiter = LocalStore.current.limiter
    var wait by remember(limiter) { mutableIntStateOf(limiter.secondsLeft()) }
    LaunchedEffect(limiter) { while (wait > 0) { delay(500); wait = limiter.secondsLeft() } }
    return wait
}

/** Used when fingerprint and face are off, or didn't work. */
@Composable
fun RevealForm() {
    val store = LocalStore.current; val nav = LocalNav.current; val scope = rememberCoroutineScope()
    var pin by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val wait = secondsToWait()
    FormFrame("Show amounts", "Show", pin.isNotEmpty() && !busy && wait == 0, {
        busy = true
        scope.launch { message = store.reveal(pin); pin = ""; busy = false; if (store.revealed) nav.closeForm() }
        false
    }) {
        Section(note = if (wait > 0) "Too many tries. Try again in $wait seconds." else message, noteIsProblem = true) {
            FieldRow("PIN", pin, "Your MoneyJar PIN", Typing.PIN, enabled = !busy && wait == 0) { pin = it }
        }
    }
}
