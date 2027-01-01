package moneyjar.phone

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import kotlinx.coroutines.launch
import moneyjar.core.PairingLink
import moneyjar.core.SyncError
import java.util.concurrent.Executors

/** Scan the Mac's QR code, then prove it's you with the password or key. */
@Composable
fun ConnectForm(start: PairingLink? = null) {
    val store = LocalStore.current; val nav = LocalNav.current; val gate = LocalGate.current; val scope = rememberCoroutineScope()
    var link by remember { mutableStateOf(start) }
    var pasted by remember { mutableStateOf("") }
    var secret by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }

    fun read(text: String) { try { link = PairingLink.parse(text); message = null } catch (e: SyncError) { message = e.message } }

    FormFrame("Connect to your Mac", null) {
        val found = link
        if (found == null) {
            Scanner(::read)
            message?.let { Problem(it) }
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                StepRow(1, "On your Mac, open MoneyJar and choose Phone in the sidebar.")
                StepRow(2, "Click Connect a phone, then Show QR code.")
                StepRow(3, "Point this camera at the code.")
            }
            Card("Can't scan it?") {
                EntryBox("Paste the code copied on your Mac", pasted, Typing.Plain) { pasted = it }
                TextButton({ read(pasted) }, enabled = pasted.isNotBlank()) { Text("Use this code") }
            }
        } else {
            Column(Modifier.fillMaxWidth().padding(top = 12.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
                ConnectPicture(Modifier.padding(bottom = 14.dp))
                Text(found.macName, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Text("Type the password you chose on this Mac, or the key it shows.", color = colors.quiet, textAlign = TextAlign.Center)
            }
            EntryBox("Password or key", secret, Typing.Password, !busy) { secret = it }
            message?.let { Problem(it) }
            Column {
                Button({
                    busy = true
                    gate.withLocalNetwork {
                        scope.launch {
                            message = store.connect(found, secret)
                            busy = false
                            secret = ""
                            if (message == null) nav.closeForm()
                        }
                    }
                }, Modifier.fillMaxWidth().height(50.dp), secret.isNotEmpty() && !busy, RoundedCornerShape(11.dp),
                   ButtonDefaults.buttonColors(colors.accentFill, Color.White, colors.accentFill.copy(alpha = .45f), Color.White)) {
                    if (busy) { CircularProgressIndicator(Modifier.size(18.dp), Color.White, 2.dp); Spacer(Modifier.width(10.dp)) }
                    Text(if (busy) "Connecting…" else "Connect and sync", fontWeight = FontWeight.SemiBold)
                }
                TextButton({ link = null; message = null; secret = "" }, Modifier.fillMaxWidth().heightIn(min = 48.dp), !busy) { Text("Scan a different code") }
            }
            Quiet("What's on this phone and what's on your Mac are combined, on both. If Android asks to find nearby devices, allow it.")
        }
    }
}

@Composable
private fun Problem(text: String) = Text(text, color = colors.spent)

/** One step of a few that are done in order. */
@Composable
private fun StepRow(number: Int, text: String) = Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
    Box(Modifier.size(24.dp).background(colors.accent.copy(alpha = .13f), CircleShape), Alignment.Center) {
        Text("$number", color = colors.accent, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
    }
    Text(text, Modifier.weight(1f))
}

@Composable
private fun EntryBox(label: String, value: String, typing: Typing, enabled: Boolean = true, onChange: (String) -> Unit) = OutlinedTextField(
    value, onChange, Modifier.fillMaxWidth(), enabled, label = { Text(label) }, singleLine = true, keyboardOptions = typing.options, shape = RoundedCornerShape(11.dp),
    visualTransformation = if (typing == Typing.Password) PasswordVisualTransformation() else VisualTransformation.None,
    colors = OutlinedTextFieldDefaults.colors(focusedContainerColor = colors.card, unfocusedContainerColor = colors.card, disabledContainerColor = colors.card, unfocusedBorderColor = colors.line))

@Composable
private fun Scanner(onFound: (String) -> Unit) {
    val context = LocalContext.current
    fun granted() = context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
    var allowed by remember { mutableStateOf(if (granted()) true else null) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed = it }
    LaunchedEffect(Unit) { if (allowed == null) ask.launch(Manifest.permission.CAMERA) }
    Box(Modifier.fillMaxWidth().height(300.dp).clip(RoundedCornerShape(18.dp)).background(if (allowed == false) colors.card else Color.Black), Alignment.Center) {
        when (allowed) {
            true -> { Camera(onFound); ScanFrame() }
            false -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text("MoneyJar can't use the camera.")
                TextButton({ context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))) }) { Text("Open Settings") }
            }
            null -> {}
        }
    }
}

/** The four corners that show where to hold the code. */
@Composable
private fun ScanFrame() = Canvas(Modifier.size(190.dp)) {
    val side = 34.dp.toPx(); val bend = 14.dp.toPx()
    val corners = Path().apply {
        for ((x, y, dx, dy) in listOf(listOf(0f, 0f, 1f, 1f), listOf(size.width, 0f, -1f, 1f), listOf(size.width, size.height, -1f, -1f), listOf(0f, size.height, 1f, -1f))) {
            moveTo(x, y + side * dy); lineTo(x, y + bend * dy); quadraticTo(x, y, x + bend * dx, y); lineTo(x + side * dx, y)
        }
    }
    drawPath(corners, Color.White, style = Stroke(4.dp.toPx(), cap = StrokeCap.Round))
}

@Composable
private fun Camera(onFound: (String) -> Unit) {
    val context = LocalContext.current; val owner = LocalLifecycleOwner.current; val found by rememberUpdatedState(onFound)
    val view = remember { PreviewView(context).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE } }
    DisposableEffect(owner) {
        val worker = Executors.newSingleThreadExecutor()
        val ready = ProcessCameraProvider.getInstance(context)
        var stopped = false
        ready.addListener({
            if (stopped) return@addListener
            val preview = Preview.Builder().build().apply { surfaceProvider = view.surfaceProvider }
            val analysis = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
            val reader = QRCodeReader()
            analysis.setAnalyzer(worker) { image -> image.use { readCode(reader, it) }?.let { text -> context.mainExecutor.execute { if (!stopped) found(text) } } }
            // No camera, or another app holds it: pasting the code still works.
            try { ready.get().run { unbindAll(); bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis) } } catch (_: Exception) {}
        }, context.mainExecutor)
        onDispose { stopped = true; if (ready.isDone) try { ready.get().unbindAll() } catch (_: Exception) {}; worker.shutdown() }
    }
    AndroidView({ view }, Modifier.fillMaxSize())
}

/** Looks for a QR code in the brightness part of a camera picture. Which way up it is doesn't matter. */
private fun readCode(reader: QRCodeReader, image: ImageProxy): String? {
    val plane = image.planes[0]
    val bytes = ByteArray(plane.buffer.remaining()).also { plane.buffer.get(it) }
    if (bytes.size < plane.rowStride * (image.height - 1) + image.width) return null
    // The last row can be shorter than the others.
    val source = PlanarYUVLuminanceSource(bytes.copyOf(plane.rowStride * image.height), plane.rowStride, image.height, 0, 0, image.width, image.height, false)
    return try { reader.decode(BinaryBitmap(HybridBinarizer(source)), mapOf(DecodeHintType.TRY_HARDER to true)).text } catch (_: ReaderException) { null } finally { reader.reset() }
}
