package com.parity.android

import android.Manifest
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.material.icons.rounded.DoNotDisturbOn
import androidx.compose.material.icons.rounded.Info
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.BatteryChargingFull
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.Sms
import androidx.compose.material.icons.rounded.UploadFile
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.animation.core.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily

class MainActivity : ComponentActivity() {
    private val tick = mutableIntStateOf(0)

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        enableEdgeToEdge()
        Bridge.setup(this)
        Sync.install(this)
        BridgeService.start(this)
        handlePairLink(intent)
        setContent { PBTheme { Home(tick.intValue) { tick.intValue++; Sync.permissionsChanged() } } }
    }

    override fun onNewIntent(i: Intent) { super.onNewIntent(i); setIntent(i); handlePairLink(i) }

    /** parity://pair?... opened from the camera app or a link. */
    private fun handlePairLink(i: Intent?) {
        val d = i?.data ?: return
        if (d.scheme != "parity") return
        i.data = null   // handle a link once, not on every rotation
        // A link can come from any app or web page, so it never pairs silently: the user must confirm which Mac it is.
        val mac = d.getQueryParameter("n") ?: "a Mac"
        val host = (d.getQueryParameter("h") ?: "").substringBefore(',')
        android.app.AlertDialog.Builder(this).setTitle("Pair with $mac?")
            .setMessage("This will give $mac (at $host) access to your messages, calls, photos and notifications. Only continue if you opened this QR code on your own Mac.")
            .setPositiveButton("Pair") { _, _ -> Bridge.start(); Bridge.pairQr(d.toString()) }
            .setNegativeButton("Cancel", null).show()
    }

    override fun onStart() { super.onStart(); Bridge.uiVisible = true; BridgeService.start(this) }
    override fun onStop() { super.onStop(); Bridge.uiVisible = false; Bridge.notifyState() }
    override fun onResume() { super.onResume(); tick.intValue++; Sync.permissionsChanged() }
}

private class Perm(val title: String, val desc: String, val icon: ImageVector, val runtime: Array<String> = emptyArray(),
                   val intent: ((Context) -> Intent)? = null, val granted: (Context) -> Boolean,
                   val runtimeFor: ((Context) -> Array<String>)? = null, val partial: ((Context) -> Boolean)? = null)

private fun perms(): List<Perm> = listOf(
    Perm("Notifications", "Shows the connection status while Parity runs", Icons.Rounded.Notifications,
        runtime = if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.POST_NOTIFICATIONS) else emptyArray(),
        granted = { Build.VERSION.SDK_INT < 33 || it.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == 0 }),
    Perm("Messages", "Read and reply to text messages from your Mac", Icons.Rounded.Sms,
        runtime = arrayOf(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.RECEIVE_SMS, Manifest.permission.READ_CONTACTS),
        granted = { c -> listOf(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.READ_CONTACTS).all { c.checkSelfPermission(it) == 0 } }),
    Perm("Calls", "See, answer and place calls from your Mac", Icons.Rounded.Call,
        runtime = arrayOf(Manifest.permission.READ_PHONE_STATE, Manifest.permission.READ_PHONE_NUMBERS, Manifest.permission.READ_CALL_LOG, Manifest.permission.CALL_PHONE, Manifest.permission.ANSWER_PHONE_CALLS),
        granted = { c -> listOf(Manifest.permission.READ_PHONE_STATE, Manifest.permission.READ_CALL_LOG, Manifest.permission.CALL_PHONE, Manifest.permission.ANSWER_PHONE_CALLS).all { c.checkSelfPermission(it) == 0 } }),
    Perm("Photos and videos", "Browse your gallery on your Mac (choose Allow all)", Icons.Rounded.PhotoLibrary,
        runtime = arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO),
        granted = { it.checkSelfPermission(Manifest.permission.READ_MEDIA_IMAGES) == 0 && it.checkSelfPermission(Manifest.permission.READ_MEDIA_VIDEO) == 0 },
        partial = { Build.VERSION.SDK_INT >= 34 && it.checkSelfPermission("android.permission.READ_MEDIA_VISUAL_USER_SELECTED") == 0 }),
    Perm("Notification access", "Mirror notifications and reply to RCS chats", Icons.Rounded.NotificationsActive,
        intent = { Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS) },
        granted = { c -> Settings.Secure.getString(c.contentResolver, "enabled_notification_listeners")?.contains(c.packageName) == true }),
    Perm("Do Not Disturb access", "Lets your Mac switch silent mode and Do Not Disturb", Icons.Rounded.DoNotDisturbOn,
        intent = { Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS) },
        granted = { it.getSystemService(android.app.NotificationManager::class.java).isNotificationPolicyAccessGranted }),
    Perm("Location (find my phone)", "Show where your phone is on the Mac. Choose “Allow all the time”.", Icons.Rounded.LocationOn,
        runtimeFor = { c ->
            // Android asks for background location separately, after the normal location permission
            if (c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != 0) arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
            else arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        },
        granted = { it.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == 0 && it.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) == 0 },
        partial = { it.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == 0 }),
    Perm("Display over other apps", "Lets your Mac set alarms and timers", Icons.Rounded.Layers,
        intent = { Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${it.packageName}")) },
        granted = { Settings.canDrawOverlays(it) }),
    Perm("Stay connected", "Don't let battery saving stop syncing", Icons.Rounded.BatteryChargingFull,
        intent = { Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${it.packageName}")) },
        granted = { it.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(it.packageName) }),
)


// ── Design tokens (same soft-UI system as the Mac app) ─────────────────────────────────────────
private class Tok(val dark: Boolean) {
    val top = if (dark) Color(0xFF121417) else Color(0xFFEEF3F8)
    val bot = if (dark) Color(0xFF0D0F11) else Color(0xFFDDE7F0)
    val card = if (dark) Color(0xFF1A1D21) else Color(0xFFF4F8FB)
    val well = if (dark) Color(0xFF0F1114) else Color(0xFFE3EBF3)
    val text = if (dark) Color(0xFFECEEF1) else Color(0xFF14212C)
    val sub = if (dark) Color(0xFF9EA4AC) else Color(0xFF4F5E6B)
    val faint = if (dark) Color(0xFF7D848D) else Color(0xFF627180)
    val ink = if (dark) Color(0xFFECEEF1) else Color(0xFF14293A)
    val inkText = if (dark) Color(0xFF121417) else Color(0xFFF1F6FA)
    val accent = Color(0xFF9DCDF0)
    val accentInk = Color(0xFF14293A)
    val good = if (dark) Color(0xFF7DC096) else Color(0xFF3F7F59)
    val bad = if (dark) Color(0xFFE58A78) else Color(0xFFB4503F)
    val hair = if (dark) Color(0x0FFFFFFF) else Color(0x17000000)
    val shade = if (dark) Color(0x99000000) else Color(0x556E766E)
    val sel = accent.copy(alpha = if (dark) 0.15f else 0.42f)
}
private val LocalTok = staticCompositionLocalOf { Tok(false) }
private val T: Tok @Composable get() = LocalTok.current

@Composable
fun PBTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val t = remember(dark) { Tok(dark) }
    val scheme = if (dark) darkColorScheme(primary = t.ink, onPrimary = t.inkText, background = t.bot, surface = t.card, onSurface = t.text)
    else lightColorScheme(primary = t.ink, onPrimary = t.inkText, background = t.bot, surface = t.card, onSurface = t.text)
    CompositionLocalProvider(LocalTok provides t) { MaterialTheme(colorScheme = scheme, typography = Typography(), content = content) }
}

@Composable
private fun Modifier.raised(radius: Int = 24, fill: Color = T.card): Modifier {
    val shape = RoundedCornerShape(radius.dp)
    return this.shadow(5.dp, shape, ambientColor = T.shade, spotColor = T.shade).clip(shape).background(fill).border(0.75.dp, T.hair, shape)
}

@Composable
private fun Modifier.well(radius: Int = 20): Modifier {
    val shape = RoundedCornerShape(radius.dp)
    return this.clip(shape).background(T.well).border(0.75.dp, T.hair, shape)
}

@Composable
private fun RoundBtn(icon: ImageVector, label: String, size: Int = 44, onClick: () -> Unit) {
    Box(Modifier.size(size.dp).raised(size / 2).clickable(onClick = onClick).semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = T.text, modifier = Modifier.size(20.dp))
    }
}

@Composable
private fun Pill(text: String, ink: Boolean = true, icon: ImageVector? = null, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val shape = RoundedCornerShape(50)
    val base = if (ink) modifier.clip(shape).background(T.ink) else modifier.raised(25)
    Row(base.clickable(enabled = enabled, onClick = onClick).height(48.dp).padding(horizontal = 22.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
        if (icon != null) { Icon(icon, null, tint = if (ink) T.inkText else T.text, modifier = Modifier.size(19.dp)); Spacer(Modifier.width(8.dp)) }
        Text(text, color = if (ink) T.inkText else T.text, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
    }
}

@Composable
private fun Orb(connected: Boolean) {
    val pulse = rememberInfiniteTransition(label = "orb")
    val k by pulse.animateFloat(0f, 1f, infiniteRepeatable(tween(2200, easing = LinearOutSlowInEasing)), label = "k")
    Box(Modifier.size(150.dp), contentAlignment = Alignment.Center) {
        if (connected) Box(Modifier.size((118 + 30 * k).dp).border(2.dp, T.accent.copy(alpha = 0.7f * (1 - k)), CircleShape))
        Box(Modifier.size(118.dp).raised(59), contentAlignment = Alignment.Center) {
            Box(Modifier.size(92.dp).clip(CircleShape).background(Brush.radialGradient(listOf(T.accent.copy(alpha = if (connected) 0.95f else 0.3f), T.accent.copy(alpha = if (connected) 0.4f else 0.1f)))),
                contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Laptop, null, tint = T.accentInk.copy(alpha = if (connected) 0.9f else 0.5f), modifier = Modifier.size(36.dp))
            }
        }
    }
}

@Composable
private fun SectionTitle(t: String) = Text(t, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, color = T.text, modifier = Modifier.padding(start = 4.dp, top = 6.dp))

// ── Screens ────────────────────────────────────────────────────────────────────────────────────
@Composable
fun Home(tick: Int, refresh: () -> Unit) {
    var version by remember { mutableIntStateOf(0) }
    DisposableEffect(Unit) {
        val l: () -> Unit = { version++ }
        Bridge.listeners.add(l)
        onDispose { Bridge.listeners.remove(l) }
    }
    val state = version + tick
    var screen by remember { mutableStateOf("home") }
    androidx.activity.compose.BackHandler(enabled = screen != "home") { screen = "home" }
    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(T.top, T.bot)))) {
        if (screen == "home") MainScreen(state) { screen = "settings" } else SettingsScreen(state, refresh) { screen = "home" }
    }
}

@Composable
private fun MainScreen(state: Int, openSettings: () -> Unit) {
    val ctx = LocalContext.current
    val paired = Bridge.paired
    val connected = Bridge.connected
    val pickFiles = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris -> uris.forEach { Bridge.sendFile(it) } }
    val missing = remember(state) { perms().count { !it.granted(ctx) } }

    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(Modifier.padding(top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("Parity", fontSize = 30.sp, fontWeight = FontWeight.SemiBold, color = T.text, letterSpacing = (-0.8).sp)
                Text(if (!paired) "Connect to your Mac" else "Your Mac connection", fontSize = 14.sp, color = T.sub)
            }
            RoundBtn(Icons.Rounded.Settings, "Settings", onClick = openSettings)
        }

        Column(Modifier.fillMaxWidth().raised(34).padding(horizontal = 18.dp, vertical = 14.dp).animateContentSize(), horizontalAlignment = Alignment.CenterHorizontally) {
            Orb(connected)
            Text(if (!paired) "Pair with your Mac" else if (connected) "Connected to\n${Bridge.macName ?: "your Mac"}" else "Looking for\n${Bridge.macName ?: "your Mac"}…",
                fontSize = 25.sp, fontWeight = FontWeight.SemiBold, color = T.text, textAlign = TextAlign.Center, lineHeight = 29.sp, letterSpacing = (-0.6).sp)
            Spacer(Modifier.height(6.dp))
            Text(if (!paired) "Scan the QR code shown on your Mac" else if (connected) "Encrypted · on your Wi-Fi or hotspot" else Bridge.status,
                fontSize = 14.sp, color = T.sub, textAlign = TextAlign.Center)
            Spacer(Modifier.height(8.dp))
        }

        if (!paired) PairCard() else {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                ActionTile("Send files", "Pick any file", Icons.Rounded.UploadFile, connected, Modifier.weight(1f)) { pickFiles.launch(arrayOf("*/*")) }
                ActionTile("Send clipboard", "Copied text", Icons.Rounded.ContentPaste, connected, Modifier.weight(1f)) {
                    val t = ctx.getSystemService(ClipboardManager::class.java).primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(ctx)?.toString()
                    if (t.isNullOrEmpty()) Bridge.toast("Clipboard is empty") else Bridge.toast(if (Bridge.sendClip(t)) "Clipboard sent to Mac" else "Not connected")
                }
            }
            if (Bridge.isRinging) Pill("Stop ringing", modifier = Modifier.fillMaxWidth(), icon = Icons.Rounded.NotificationsOff) { Bridge.ring(false) }
            if (missing > 0) {
                Row(Modifier.fillMaxWidth().raised(24).clickable(onClick = openSettings).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(40.dp).well(20), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.ErrorOutline, null, tint = T.bad, modifier = Modifier.size(20.dp)) }
                    Spacer(Modifier.width(14.dp))
                    Column(Modifier.weight(1f)) {
                        Text("Finish setup", fontWeight = FontWeight.SemiBold, color = T.text)
                        Text("$missing access ${if (missing == 1) "item is" else "items are"} still off, so some Mac features won\u2019t work.", fontSize = 13.sp, color = T.sub)
                    }
                    Icon(Icons.Rounded.ChevronRight, null, tint = T.faint)
                }
            }
        }
    }
}

@Composable
private fun ActionTile(title: String, sub: String, icon: ImageVector, enabled: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Column(modifier.raised(26).clickable(enabled = enabled, onClick = onClick).padding(10.dp).padding(bottom = 6.dp)) {
        Box(Modifier.fillMaxWidth().height(76.dp).clip(RoundedCornerShape(18.dp)).background(T.sel).padding(12.dp), contentAlignment = Alignment.BottomStart) {
            Icon(icon, null, tint = T.text.copy(alpha = if (enabled) 1f else 0.4f), modifier = Modifier.size(26.dp))
        }
        Text(title, fontWeight = FontWeight.SemiBold, color = T.text.copy(alpha = if (enabled) 1f else 0.5f), modifier = Modifier.padding(start = 6.dp, top = 10.dp))
        Text(if (enabled) sub else "Mac offline", fontSize = 13.sp, color = T.sub, modifier = Modifier.padding(start = 6.dp))
    }
}

@Composable
private fun PairCard() {
    var code by remember { mutableStateOf("") }
    var ip by remember { mutableStateOf("") }
    var manual by remember { mutableStateOf(false) }
    val ctx = LocalContext.current
    Column(Modifier.fillMaxWidth().raised(28).padding(18.dp).animateContentSize(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Pill("Scan QR code", icon = Icons.Rounded.QrCodeScanner, modifier = Modifier.fillMaxWidth()) {
            val opts = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
            GmsBarcodeScanning.getClient(ctx, opts).startScan()
                .addOnSuccessListener { Bridge.start(); Bridge.pairQr(it.rawValue ?: "") }
                .addOnFailureListener { if (it.message?.contains("cancel", true) != true) Bridge.toast("Couldn't scan: ${it.message}") }
        }
        Text("No camera? Enter the 6-digit code from your Mac, then choose it below.", fontSize = 13.sp, color = T.sub)
        Box(Modifier.fillMaxWidth().height(60.dp).well(30), contentAlignment = Alignment.Center) {
            androidx.compose.foundation.text.BasicTextField(value = code, onValueChange = { if (it.length <= 6 && it.all(Char::isDigit)) code = it }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                textStyle = androidx.compose.ui.text.TextStyle(fontSize = 26.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 8.sp, textAlign = TextAlign.Center, color = T.text, fontFamily = FontFamily.Monospace),
                cursorBrush = androidx.compose.ui.graphics.SolidColor(T.text), modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp),
                decorationBox = { inner -> if (code.isEmpty()) Text("000000", fontSize = 26.sp, letterSpacing = 8.sp, color = T.faint.copy(alpha = 0.5f), fontFamily = FontFamily.Monospace, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth()); inner() })
        }
        val macs = Bridge.discovered.toMap()
        if (macs.isEmpty()) Text("Searching your network…", fontSize = 13.sp, color = T.sub)
        macs.forEach { (name, hp) ->
            Pill("Pair with $name", ink = false, icon = Icons.Rounded.Laptop, modifier = Modifier.fillMaxWidth()) {
                if (code.length == 6) Bridge.pair(hp.first, hp.second, code) else Bridge.toast("Enter the 6-digit code first")
            }
        }
        Text(if (manual) "Hide manual option" else "Mac not listed? Enter its IP address", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = T.sub,
            modifier = Modifier.clickable { manual = !manual }.padding(vertical = 4.dp))
        if (manual) {
            Box(Modifier.fillMaxWidth().height(52.dp).well(26).padding(horizontal = 20.dp), contentAlignment = Alignment.CenterStart) {
                androidx.compose.foundation.text.BasicTextField(value = ip, onValueChange = { ip = it }, singleLine = true, textStyle = androidx.compose.ui.text.TextStyle(fontSize = 15.sp, color = T.text),
                    cursorBrush = androidx.compose.ui.graphics.SolidColor(T.text), modifier = Modifier.fillMaxWidth(),
                    decorationBox = { inner -> if (ip.isEmpty()) Text("Mac IP address", fontSize = 15.sp, color = T.faint); inner() })
            }
            Pill("Pair using IP", ink = false, modifier = Modifier.fillMaxWidth()) {
                if (ip.isNotBlank() && code.length == 6) Bridge.pair(ip.trim(), Bridge.PORT, code) else Bridge.toast("Enter the IP and the code")
            }
        }
        if (Bridge.status.isNotEmpty() && Bridge.status != "Not paired") Text(Bridge.status, fontSize = 13.sp, color = T.sub)
    }
}

@Composable
private fun SettingsScreen(state: Int, refresh: () -> Unit, back: () -> Unit) {
    val ctx = LocalContext.current
    val paired = Bridge.paired
    // Re-check every permission whenever the screen comes back (after a system dialog or Settings page) and after each result.
    var rev by remember { mutableIntStateOf(0) }
    val askPerms = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { rev++; refresh() }
    // Some phones apply a grant a moment after the dialog closes, so also re-check once a second while this screen is open.
    LaunchedEffect(Unit) { while (true) { kotlinx.coroutines.delay(1000); rev++ } }
    DisposableEffect(ctx) {
        val lc = (ctx as? androidx.activity.ComponentActivity)?.lifecycle
        val obs = androidx.lifecycle.LifecycleEventObserver { _, e -> if (e == androidx.lifecycle.Lifecycle.Event.ON_RESUME) rev++ }
        lc?.addObserver(obs)
        onDispose { lc?.removeObserver(obs) }
    }
    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(Modifier.padding(top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            RoundBtn(Icons.Rounded.ArrowBack, "Back", onClick = back)
            Spacer(Modifier.width(14.dp))
            Column {
                Text("Settings", fontSize = 30.sp, fontWeight = FontWeight.SemiBold, color = T.text, letterSpacing = (-0.8).sp)
            }
        }
        Row(Modifier.fillMaxWidth().raised(26).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(48.dp).well(24), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Laptop, null, tint = T.sub) }
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(if (paired) (Bridge.macName ?: "Paired Mac") else "No Mac paired", fontWeight = FontWeight.SemiBold, fontSize = 16.sp, color = T.text)
                Text(if (!paired) "Not paired" else if (Bridge.connected) "Connected, encrypted" else "Offline", fontSize = 13.sp, color = if (Bridge.connected) T.good else T.sub)
            }
            if (paired) Pill("Forget", ink = false, onClick = { Bridge.forget(); back() })
        }

        SectionTitle("Access for Mac features")
        Text("Parity only reads what you allow. Each item powers one feature on your Mac; leave off what you don\u2019t need.", fontSize = 13.sp, color = T.sub, modifier = Modifier.padding(horizontal = 4.dp))
        Column(Modifier.fillMaxWidth().raised(26)) {
            val list = perms()
            list.forEachIndexed { i, p ->
                val ok = remember(state, rev) { p.granted(ctx) }
                // Some of it is allowed but not all (e.g. "Select photos", or location "only while using"): offer to finish in app settings.
                val part = !ok && remember(state, rev) { p.partial?.invoke(ctx) ?: p.runtime.any { ctx.checkSelfPermission(it) == 0 } }
                Row(Modifier.fillMaxWidth().clickable(enabled = !ok) {
                    if (part) ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    else if (p.runtimeFor != null) askPerms.launch(p.runtimeFor.invoke(ctx))
                    else if (p.runtime.isNotEmpty()) askPerms.launch(p.runtime)
                    else p.intent?.let { ctx.startActivity(it(ctx).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                }.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(40.dp).well(20), contentAlignment = Alignment.Center) { Icon(p.icon, null, tint = T.sub, modifier = Modifier.size(20.dp)) }
                    Spacer(Modifier.width(14.dp))
                    Column(Modifier.weight(1f)) {
                        Text(p.title, fontWeight = FontWeight.Medium, fontSize = 15.sp, color = T.text)
                        Text(if (part) "Partly allowed. Tap Finish, then Permissions, and choose Allow all." else p.desc, fontSize = 12.sp, color = if (part) T.bad else T.sub, lineHeight = 16.sp)
                    }
                    Spacer(Modifier.width(10.dp))
                    if (ok) Row(verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Check, null, tint = T.good, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(4.dp)); Text("On", fontSize = 13.sp, color = T.good, fontWeight = FontWeight.Medium) }
                    else Box(Modifier.clip(RoundedCornerShape(50)).background(T.ink).padding(horizontal = 14.dp, vertical = 7.dp)) { Text(if (part) "Finish" else "Allow", color = T.inkText, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
                }
                if (i < list.lastIndex) Box(Modifier.padding(start = 70.dp).fillMaxWidth().height(0.75.dp).background(T.hair))
            }
        }
        if (paired) KeepAliveCard(ctx)
        Text("Everything stays on your network and is encrypted between this phone and your Mac.", fontSize = 12.sp, color = T.sub, modifier = Modifier.padding(horizontal = 4.dp))
    }
}

/** Many makers (Samsung, Xiaomi, Oppo, Vivo, Huawei, OnePlus…) stop background apps. These steps are matched to the phone's brand. */
private fun keepAliveSteps(): Pair<String, List<String>> {
    val m = Build.MANUFACTURER.lowercase()
    val common = "Settings \u2192 Apps \u2192 Parity \u2192 Battery \u2192 choose \u201cUnrestricted\u201d (or \u201cNo restrictions\u201d)."
    return when {
        "samsung" in m -> "Keep connected (Samsung)" to listOf(common, "Settings \u2192 Battery \u2192 Background usage limits \u2192 Never sleeping apps \u2192 add Parity.",
            "Leave \u201cPut unused apps to sleep\u201d off for Parity.", "Recent apps: tap the Parity icon \u2192 \u201cKeep open\u201d (lock).")
        "xiaomi" in m || "redmi" in m || "poco" in m -> "Keep connected (Xiaomi)" to listOf(common, "Settings \u2192 Apps \u2192 Manage apps \u2192 Parity \u2192 turn on \u201cAutostart\u201d.",
            "Battery saver on Parity: choose \u201cNo restrictions\u201d.", "Recent apps: pull the Parity card down to lock it.")
        "oppo" in m || "realme" in m || "oneplus" in m -> "Keep connected (${Build.MANUFACTURER})" to listOf(common, "Allow \u201cAuto-launch\u201d and \u201cBackground activity\u201d for Parity in its App info.",
            "Recent apps: lock the Parity card.")
        "vivo" in m || "iqoo" in m -> "Keep connected (vivo)" to listOf(common, "Settings \u2192 Battery \u2192 Background power consumption \u2192 Parity \u2192 Allow.", "Allow \u201cAutostart\u201d for Parity.")
        "huawei" in m || "honor" in m -> "Keep connected (${Build.MANUFACTURER})" to listOf(common, "Settings \u2192 Battery \u2192 App launch \u2192 Parity \u2192 manage manually \u2192 turn on all three switches.")
        else -> "Keep connected" to listOf(common, "If your phone has an \u201cAutostart\u201d, \u201cAuto-launch\u201d or \u201cSleeping apps\u201d list, allow Parity there.", "Recent apps: lock the Parity card.")
    }
}

@Composable
private fun KeepAliveCard(ctx: Context) {
    var open by remember { mutableStateOf(false) }
    val (title, steps) = remember { keepAliveSteps() }
    Column(Modifier.fillMaxWidth().raised(26).clickable { open = !open }.padding(16.dp).animateContentSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(40.dp).well(20), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Info, null, tint = T.sub, modifier = Modifier.size(20.dp)) }
            Spacer(Modifier.width(14.dp))
            Text(title, fontWeight = FontWeight.Medium, color = T.text, modifier = Modifier.weight(1f))
            Icon(if (open) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, tint = T.faint)
        }
        if (open) {
            steps.forEachIndexed { i, t -> Text("${i + 1}. $t", fontSize = 13.sp, color = T.sub) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 4.dp)) {
                Pill("Battery", ink = false) { ctx.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                Pill("App settings", ink = false) { ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
            }
        }
    }
}
