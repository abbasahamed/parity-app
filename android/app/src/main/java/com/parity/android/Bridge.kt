package com.parity.android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.service.notification.StatusBarNotification
import android.util.Base64
import android.widget.Toast
import org.json.JSONArray
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import android.content.Intent
import android.app.PendingIntent
import java.io.OutputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Everything the phone does for the Mac lives here; the service and listeners are thin wrappers. */
object Bridge {
    const val PORT = 8788
    const val CH_STATUS = "status"
    const val CH_EVENTS = "events"

    private lateinit var app: Context
    val context: Context get() = app
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val http = OkHttpClient.Builder()
        .pingInterval(20, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    @Volatile private var ws: WebSocket? = null
    @Volatile private var generation = 0
    @Volatile private var authFailed = false
    private var running = false
    private var nextOut = 1
    private var nextNotifId = 100
    private var lastBattery: Pair<Int, Boolean>? = null

    /** True while the Parity screen is showing. The background service stays up only while connected or while this is true. */
    @Volatile var uiVisible = false
    @Volatile var connected = false; private set
    @Volatile var connecting = false; private set
    @Volatile var status = "Starting…"; private set
    var isRinging = false; private set
    val discovered = LinkedHashMap<String, Pair<String, Int>>()
    val listeners = CopyOnWriteArrayList<() -> Unit>()

    private val prefs get() = app.getSharedPreferences("pb", Context.MODE_PRIVATE)
    private val deviceId: String
        get() = prefs.getString("id", null) ?: UUID.randomUUID().toString().also { prefs.edit().putString("id", it).apply() }
    private val deviceName: String
        get() = Settings.Global.getString(app.contentResolver, "device_name") ?: Build.MODEL
    /** The pairing secret never touches disk in the clear: it is wrapped with a hardware-backed Android Keystore key. */
    private val secret: ByteArray? get() {
        prefs.getString("secretK", null)?.let { return Vault.open(it) }
        // one-time migration of a secret saved by an older build
        val old = prefs.getString("secret", null)?.let { Base64.decode(it, Base64.NO_WRAP) } ?: return null
        prefs.edit().putString("secretK", Vault.seal(old)).remove("secret").apply()
        return old
    }
    private fun saveSecret(s: ByteArray) { prefs.edit().putString("secretK", Vault.seal(s)).remove("secret").apply() }
    @Volatile private var session: Session? = null
    private class PairCtx(val keys: PBCrypto.EcKeys, val code: String) { var secret: ByteArray? = null; var pubM: ByteArray? = null }
    private var pairCtx: PairCtx? = null
    private var helloNp: ByteArray? = null
    val macName: String? get() = prefs.getString("mac", null)
    val paired: Boolean get() = secret != null

    fun setup(ctx: Context) {
        if (::app.isInitialized) return
        app = ctx.applicationContext
        val nm = app.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH_STATUS, "Connection status", NotificationManager.IMPORTANCE_LOW))
        nm.createNotificationChannel(NotificationChannel(CH_EVENTS, "Transfers", NotificationManager.IMPORTANCE_DEFAULT))
    }

    // MARK: lifecycle -------------------------------------------------------------------------

    fun start() {
        if (running) return
        running = true
        startDiscovery()
        watchNetwork()
        connectSaved()
    }

    fun stop() {
        running = false
        generation++
        ws?.cancel(); ws = null
        connected = false; connecting = false
        main.removeCallbacks(retryRunnable)
        stopDiscovery()
        unwatchNetwork()
        setStatus("Stopped")
    }

    fun forget() {
        prefs.edit().remove("secret").remove("secretK").remove("mac").remove("host").apply()
        session = null
        generation++
        ws?.cancel(); ws = null
        connected = false; connecting = false
        setStatus("Not paired")
    }

    private fun setStatus(s: String) { status = s; notifyState() }
    fun notifyState() { main.post { listeners.forEach { it() } } }
    fun toast(msg: String) { main.post { Toast.makeText(app, msg, Toast.LENGTH_SHORT).show() } }

    private fun postEvent(title: String, text: String) {
        val n = Notification.Builder(app, CH_EVENTS).setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title).setContentText(text).setAutoCancel(true).build()
        try { app.getSystemService(NotificationManager::class.java).notify(nextNotifId++, n) } catch (_: Exception) {}
    }

    // MARK: connection ------------------------------------------------------------------------

    private val retryRunnable = Runnable { connectSaved() }
    private var backoff = 2000L
    /** Exponential back-off (2 s, 4 s ... 30 s). A network change retries immediately. */
    private fun retry(ms: Long = -1) {
        val d = if (ms >= 0) ms else if (hotspotActive()) minOf(backoff, 5000L) else backoff
        if (ms < 0) backoff = minOf(30_000L, backoff * 2)
        main.removeCallbacks(retryRunnable); main.postDelayed(retryRunnable, d)
    }
    private var netCallback: ConnectivityManager.NetworkCallback? = null
    private fun watchNetwork() {
        if (netCallback != null) return
        val cm = app.getSystemService(ConnectivityManager::class.java) ?: return
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                main.post { if (running && !connected && !connecting && secret != null) { backoff = 2000L; connectSaved() } }
            }
        }
        netCallback = cb
        runCatching { cm.registerDefaultNetworkCallback(cb) }
    }
    private fun unwatchNetwork() {
        val cb = netCallback ?: return
        runCatching { app.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(cb) }
        netCallback = null
    }

    fun connectSaved() {
        if (!running || connected || connecting) return
        if (secret == null) { setStatus("Not paired"); return }
        val d = discovered[macName]
        val host = d?.first ?: prefs.getString("host", null)
        val port = d?.second ?: prefs.getInt("port", PORT)
        // Not found by Bonjour (typical when the Mac joined this phone's hotspot): look for it on the local subnets.
        if (d == null) scanLan()
        if (host == null) { setStatus(if (hotspotActive()) "Hotspot on, looking for your Mac…" else "Looking for your Mac…"); retry(if (hotspotActive()) 4000 else -1); return }
        open(host, port, null)
    }

    // MARK: hotspot / no-router discovery ------------------------------------------------------

    /** Private IPv4 interfaces the phone itself serves or sits on, except cellular/VPN. Hotspot = ap0 / swlan0 / wlan1. */
    private fun localSubnets(): List<Pair<String, Boolean>> = runCatching {
        NetworkInterface.getNetworkInterfaces().toList().filter { it.isUp && !it.isLoopback && !it.isVirtual }
            .filter { n -> listOf("rmnet", "ccmni", "tun", "ppp", "dummy", "v4-").none { n.name.startsWith(it) } }
            .flatMap { n -> n.interfaceAddresses.filter { it.address is Inet4Address && it.address.isSiteLocalAddress && it.networkPrefixLength in 16..30 }
                .map { a -> a.address.hostAddress!! to (n.name.startsWith("ap") || n.name.startsWith("swlan") || n.name == "wlan1") } }
    }.getOrDefault(emptyList())

    fun hotspotActive() = localSubnets().any { it.second }

    @Volatile private var scanning = false
    @Volatile private var lastScan = 0L
    /** Finds a Parity Mac by probing port 8788 across the /24 around each local address. Safe: the handshake still needs the pairing secret. */
    private fun scanLan() {
        if (scanning || connected || connecting || secret == null) return
        val now = System.currentTimeMillis()
        if (now - lastScan < 6000) return
        val subs = localSubnets()
        if (subs.isEmpty()) return
        scanning = true; lastScan = now
        Thread {
            try {
                val own = subs.map { it.first }.toSet()
                // the hotspot subnet first, then everything else
                val targets = subs.sortedByDescending { it.second }.flatMap { (ip, _) ->
                    val base = ip.substringBeforeLast('.')
                    (1..254).map { "$base.$it" }.filter { it !in own }
                }.distinct()
                val pool = Executors.newFixedThreadPool(48)
                val hits = CopyOnWriteArrayList<String>()
                targets.forEach { h ->
                    pool.execute {
                        if (hits.isNotEmpty()) return@execute
                        runCatching { Socket().use { it.connect(InetSocketAddress(h, PORT), 350); hits.add(h) } }
                    }
                }
                pool.shutdown(); pool.awaitTermination(25, TimeUnit.SECONDS)
                val h = hits.firstOrNull()
                if (h != null) main.post {
                    if (running && !connected && !connecting) { prefs.edit().putString("host", h).apply(); open(h, PORT, null) }
                }
            } finally { scanning = false }
        }.start()
    }

    /** Only private LAN addresses are ever paired with: a link or QR code can't send this phone to a server on the internet. */
    fun isLocalHost(h: String): Boolean {
        if (h.endsWith(".local")) return h.length > 6 && h.all { it.isLetterOrDigit() || it == '.' || it == '-' }
        val p = h.split('.').mapNotNull { it.toIntOrNull() }
        if (p.size != 4 || p.any { it !in 0..255 }) return false
        return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && p[1] in 16..31) || (p[0] == 169 && p[1] == 254)
    }

    /** Pair with the 6-digit code, or with the secret from a QR code (via = "qr"). */
    fun pair(host: String, port: Int, code: String, via: String = "code") = main.post {
        if (!isLocalHost(host)) { toast("Use your Mac's address on this Wi-Fi (like 192.168.1.20)"); return@post }
        connected = false
        pairQueue.clear()
        open(host, port, code, via)
    }

    private val pairQueue = ArrayDeque<Pair<String, Int>>()

    /** parity://pair?h=ip1,ip2&p=8788&n=Mac&c=token  (from the QR code on the Mac). Tries each address in turn. */
    fun pairQr(text: String): Boolean {
        val u = runCatching { Uri.parse(text.trim()) }.getOrNull() ?: return false
        if (u.scheme != "parity" || u.host != "pair") { toast("That isn't a Parity QR code"); return false }
        val hosts = (u.getQueryParameter("h") ?: "").split(',').map { it.trim() }.filter { it.isNotEmpty() && isLocalHost(it) }
        val token = u.getQueryParameter("c") ?: ""
        val port = u.getQueryParameter("p")?.toIntOrNull() ?: PORT
        if (hosts.isEmpty() || token.length < 16) { toast("This QR code is incomplete or points outside your local network"); return false }
        main.post {
            connected = false
            pairQueue.clear()
            hosts.drop(1).forEach { pairQueue.add(it to port) }
            open(hosts[0], port, token, "qr")
        }
        return true
    }

    private fun open(host: String, port: Int, code: String?, via: String = "code") {
        ws?.cancel()
        session = null
        authFailed = false
        connecting = true; connected = false
        setStatus(if (code != null) "Pairing…" else "Connecting to ${macName ?: host}…")
        val gen = ++generation
        ws = http.newWebSocket(Request.Builder().url("ws://$host:$port/").build(), Listener(gen, host, port, code, via))
    }

    private class Listener(val gen: Int, val host: String, val port: Int, val code: String?, val via: String = "code") : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            if (gen != generation) return
            val o = JSONObject().put("id", deviceId).put("name", deviceName)
            if (code != null) {
                val ctx = PairCtx(PBCrypto.EcKeys(), code); pairCtx = ctx
                o.put("t", "pair1").put("pub", b64(ctx.keys.rawPub)).put("via", via)
            } else {
                val np = PBCrypto.random(16); helloNp = np
                o.put("t", "hello").put("np", b64(np))
            }
            webSocket.send(o.toString())
        }
        override fun onMessage(webSocket: WebSocket, text: String) {
            if (gen != generation) return
            try { handshake(host, port, JSONObject(text)) } catch (_: Exception) { webSocket.cancel() }
        }
        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            if (gen != generation) return
            val s = session ?: return
            val f = s.open(bytes.toByteArray())
            if (f == null) { webSocket.cancel(); return }      // forged / replayed frame
            if (f.first == 0) try { onText(JSONObject(String(f.second))) } catch (_: Exception) {} else onBinary(f.second)
        }
        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null) }
        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { closed(gen, null) }
        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { closed(gen, t.message) }
    }

    private fun b64(b: ByteArray) = Base64.encodeToString(b, Base64.NO_WRAP)
    private fun unb64(s: String) = Base64.decode(s, Base64.NO_WRAP)

    private fun closed(gen: Int, why: String?) {
        if (gen != generation) return
        connected = false; connecting = false; session = null
        for (f in incoming.values) runCatching { f.os.close() }
        incoming.clear()
        if (authFailed) return
        if (pairCtx != null && pairQueue.isNotEmpty()) {          // QR pairing: that address didn't answer, try the next
            val (h, p) = pairQueue.removeFirst()
            val code = pairCtx!!.code
            main.post { open(h, p, code, "qr") }
            return
        }
        if (pairCtx != null) { pairCtx = null; setStatus("Couldn't reach the Mac. Same Wi-Fi or hotspot?"); return }
        setStatus("Disconnected, retrying…")
        main.post { retry() }
    }

    /** Plaintext handshake messages: pair2/pair4 (first pairing) and hello2 (reconnect). */
    private fun handshake(host: String, port: Int, o: JSONObject) {
        when (o.optString("t")) {
            "pair2" -> {
                val ctx = pairCtx ?: return
                val pubM = unb64(o.getString("pub"))
                if (pubM.size != 65) { fatal("Mac sent a bad key"); return }
                val s = PBCrypto.hkdf(ctx.keys.shared(pubM), ctx.code.toByteArray(), "pb2 secret")
                ctx.secret = s; ctx.pubM = pubM
                val proof = PBCrypto.hmac(s, "p".toByteArray(), ctx.keys.rawPub, pubM)
                ws?.send(JSONObject().put("t", "pair3").put("proof", b64(proof)).toString())
            }
            "pair4" -> {
                val ctx = pairCtx ?: return
                val s = ctx.secret ?: return
                val pubM = ctx.pubM ?: return
                val expect = PBCrypto.hmac(s, "m".toByteArray(), pubM, ctx.keys.rawPub)
                if (!PBCrypto.equal(expect, unb64(o.getString("proof")))) { fatal("Mac failed verification"); return }
                saveSecret(s)
                prefs.edit().putString("mac", o.optString("mac", "Mac")).putString("host", host).putInt("port", port).apply()
                session = Session(s, ctx.keys.rawPub + pubM)
                pairCtx = null
                ready()
            }
            "hello2" -> {
                val s = secret ?: return
                val np = helloNp ?: return
                val nm = unb64(o.getString("nm"))
                val expect = PBCrypto.hmac(s, "m".toByteArray(), np, nm)
                if (!PBCrypto.equal(expect, unb64(o.getString("proof")))) { fatal("Mac failed verification"); return }
                prefs.edit().putString("mac", o.optString("mac", macName ?: "Mac")).putString("host", host).putInt("port", port).apply()
                session = Session(s, np + nm)
                sendRaw(JSONObject().put("t", "ready"))
                ready()
            }
            "error" -> {
                authFailed = true
                val msg = o.optString("msg", "Error")
                if (msg == "Not paired") prefs.edit().remove("secret").remove("secretK").apply()
                connecting = false
                setStatus(if (msg == "Not paired") "Mac doesn't know this phone. Pair again." else msg)
            }
        }
    }

    private fun fatal(msg: String) { authFailed = true; connecting = false; ws?.cancel(); setStatus(msg) }

    // MARK: encrypted messages + RPC ----------------------------------------------------------

    /** op -> handler. Handlers run on a worker thread and return a JSONObject (or throw). */
    val handlers = HashMap<String, (JSONObject) -> JSONObject>()
    private val rpcExec = Executors.newFixedThreadPool(3)

    private fun onText(o: JSONObject) {
        when (o.optString("t")) {
            "clip" -> setClip(o.getString("text"))
            "notif_open" -> main.post { sendRaw(JSONObject().put("t", "notif_open_res").put("key", o.getString("key")).put("ok", openNotification(o.getString("key")))) }
            "notif_dismiss" -> NotifListener.instance?.cancelNotification(o.getString("key"))
            "ring" -> ring(true)
            "ring_stop" -> ring(false)
            "ping" -> sendRaw(JSONObject().put("t", "pong"))
            "notif_reply" -> rpcExec.execute {
                val ok = NotifReplies.replyKey(o.getString("key"), o.getString("text"))
                if (!ok) toast("Couldn't reply: the notification is gone")
            }
            "file_start" -> fileStart(o.getInt("idx"), o.optString("name", "file"), o)
            "file_end" -> fileEnd(o.getInt("idx"))
            "req" -> {
                val rid = o.getInt("rid"); val op = o.getString("op"); val args = o.optJSONObject("args") ?: JSONObject()
                rpcExec.execute {
                    try {
                        val h = handlers[op] ?: throw IllegalArgumentException("Unknown op $op")
                        send(JSONObject().put("t", "res").put("rid", rid).put("data", h(args)))
                    } catch (e: Exception) {
                        send(JSONObject().put("t", "res").put("rid", rid).put("err", e.message ?: e.javaClass.simpleName))
                    }
                }
            }
        }
    }

    private fun ready() {
        backoff = 2000L
        connected = true; connecting = false
        setStatus("Connected to ${macName ?: "Mac"}")
        lastBattery?.let { sendBattery(it.first, it.second) }
        syncNotifications()
        main.post { readyHooks.forEach { it() } }
    }
    val readyHooks = CopyOnWriteArrayList<() -> Unit>()

    /** Encrypts and enqueues in one step so frame counters match the queue order. */
    private fun sendFrame(type: Int, payload: ByteArray, len: Int = payload.size): Boolean {
        val sock = ws ?: return false
        synchronized(this) {
            val s = session ?: return false
            return sock.send(s.seal(type, payload, len).toByteString())
        }
    }
    private fun sendRaw(o: JSONObject): Boolean = sendFrame(0, o.toString().toByteArray())
    fun send(o: JSONObject): Boolean = connected && sendRaw(o)

    // MARK: clipboard / battery / notifications ----------------------------------------------

    fun sendClip(text: String): Boolean = send(JSONObject().put("t", "clip").put("text", text))

    private fun setClip(text: String) = main.post {
        app.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Mac", text))
    }

    fun battery(level: Int, charging: Boolean) {
        if (lastBattery == level to charging) return
        lastBattery = level to charging
        sendBattery(level, charging)
    }
    private fun sendBattery(level: Int, charging: Boolean) {
        send(JSONObject().put("t", "battery").put("level", level).put("charging", charging))
    }

    /** Sends every notification currently in the shade, then the list of keys so the Mac can drop the ones that are gone. */
    private fun syncNotifications() {
        rpcExec.execute {
            val active = runCatching { NotifListener.instance?.activeNotifications?.toList() }.getOrNull() ?: return@execute
            val keys = JSONArray()
            for (sbn in active.sortedBy { it.postTime }) if (forward(sbn, sync = true)) keys.put(sbn.key)
            send(JSONObject().put("t", "notif_sync").put("keys", keys))
        }
    }

    fun forward(sbn: StatusBarNotification, sync: Boolean = false): Boolean {
        if (!connected || sbn.packageName == app.packageName || sbn.isOngoing) return false
        val n = sbn.notification
        if ((n.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return false
        val ex = n.extras
        val title = ex.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = (ex.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: ex.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: ""
        if (title.isEmpty() && text.isEmpty()) return false
        val label = try {
            app.packageManager.getApplicationLabel(app.packageManager.getApplicationInfo(sbn.packageName, 0)).toString()
        } catch (_: Exception) { sbn.packageName }
        val canReply = NotifReplies.rememberAny(sbn)
        // Sender picture / brand logo (Google Messages puts it in the large icon) and the app's own icon.
        val pic = try { drawableB64(n.getLargeIcon()?.loadDrawable(app)) } catch (_: Exception) { null }
        val icon = if (sentIcons.add(sbn.packageName)) try { drawableB64(app.packageManager.getApplicationIcon(sbn.packageName)) } catch (_: Exception) { null } else null
        send(JSONObject().put("t", "notif").put("sync", sync).put("time", sbn.postTime).put("pic", pic ?: "").put("icon", icon ?: "").put("key", sbn.key).put("pkg", sbn.packageName)
            .put("app", label).put("title", title).put("text", text).put("reply", canReply)
            .put("cat", if (n.category == Notification.CATEGORY_MESSAGE) "msg" else (n.category ?: "")))
        return true
    }

    private val sentIcons = HashSet<String>()
    private fun drawableB64(d: android.graphics.drawable.Drawable?, px: Int = 96): String? {
        d ?: return null
        val b = android.graphics.Bitmap.createBitmap(px, px, android.graphics.Bitmap.Config.ARGB_8888)
        d.setBounds(0, 0, px, px); d.draw(android.graphics.Canvas(b))
        val o = java.io.ByteArrayOutputStream(); b.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, o)
        return Base64.encodeToString(o.toByteArray(), Base64.NO_WRAP)
    }

    /** Fires the notification's own tap action on the phone, exactly as if it had been tapped in the shade. */
    private fun openNotification(key: String): Boolean {
        val sbn = runCatching { NotifListener.instance?.activeNotifications?.firstOrNull { it.key == key } }.getOrNull()
        val pi = sbn?.notification?.contentIntent
        if (pi != null) {
            val ok = runCatching {
                if (Build.VERSION.SDK_INT >= 34) {
                    val o = android.app.ActivityOptions.makeBasic()
                    o.setPendingIntentBackgroundActivityStartMode(android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
                    pi.send(app, 0, null, null, null, null, o.toBundle())
                } else pi.send()
            }.isSuccess
            if (ok) return true
        }
        // The notification is gone or has no tap action: open the app that posted it.
        val pkg = sbn?.packageName ?: return false
        val li = app.packageManager.getLaunchIntentForPackage(pkg) ?: return false
        return runCatching { app.startActivity(li.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess
    }

    fun gone(key: String) { send(JSONObject().put("t", "notif_gone").put("key", key)) }

    // MARK: files ------------------------------------------------------------------------------

    private class Incoming(val os: OutputStream, val uri: Uri, val name: String, val mmsTo: String)
    private val incoming = HashMap<Int, Incoming>()

    private fun fileStart(idx: Int, name: String, meta: JSONObject) {
        if (incoming.size >= 16) return
        val cr = app.contentResolver
        val cv = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name.substringAfterLast('/').substringAfterLast('\\').filter { it.code >= 32 }.trimStart('.').take(120).ifBlank { "file" })
            put(MediaStore.MediaColumns.RELATIVE_PATH, "Download/Parity")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv) ?: return
        val os = (cr.openOutputStream(uri) ?: return).buffered(1 shl 20)
        incoming[idx] = Incoming(os, uri, name, meta.optString("mmsTo", ""))
    }

    private fun onBinary(b: ByteArray) {
        if (b.size < 4) return
        val idx = ((b[0].toInt() and 255) shl 24) or ((b[1].toInt() and 255) shl 16) or
            ((b[2].toInt() and 255) shl 8) or (b[3].toInt() and 255)
        val f = incoming[idx] ?: return
        f.os.write(b, 4, b.size - 4)
    }

    private fun fileEnd(idx: Int) {
        val f = incoming.remove(idx) ?: return
        runCatching { f.os.close() }
        app.contentResolver.update(f.uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
        if (f.mmsTo.isNotEmpty()) { openInMessages(f.uri, f.mmsTo, f.name); return }
        postEvent("Received from ${macName ?: "Mac"}", "${f.name} → Downloads/Parity")
    }

    /** Android doesn't let apps send MMS silently, so the photo opens in Google Messages addressed to the contact; tap Send. */
    private fun openInMessages(uri: Uri, address: String, name: String) {
        val i = Intent(Intent.ACTION_SEND).setType(app.contentResolver.getType(uri) ?: "image/*")
            .putExtra(Intent.EXTRA_STREAM, uri).putExtra("address", address).putExtra("sms_body", "")
            .setPackage("com.google.android.apps.messaging")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val pi = PendingIntent.getActivity(app, nextNotifId, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n = Notification.Builder(app, CH_EVENTS).setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle("Photo ready to send").setContentText("Tap to finish sending $name in Messages")
            .setContentIntent(pi).setAutoCancel(true).build()
        try { app.getSystemService(NotificationManager::class.java).notify(nextNotifId++, n) } catch (_: Exception) {}
        main.post { runCatching { app.startActivity(i) } }
    }

    /** Streams a file to the Mac. Calls [done] on a background thread when finished (or failed). */
    fun sendFile(uri: Uri, extra: JSONObject? = null, done: () -> Unit = {}) {
        io.execute {
            try {
                val sock = ws
                if (!connected || sock == null) { toast("Not connected to your Mac"); return@execute }
                val cr = app.contentResolver
                var name = uri.lastPathSegment ?: "file"
                var size = -1L
                cr.query(uri, null, null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val n = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        val s = c.getColumnIndex(OpenableColumns.SIZE)
                        if (n >= 0) name = c.getString(n)
                        if (s >= 0) size = c.getLong(s)
                    }
                }
                val idx = nextOut++
                val start = JSONObject().put("t", "file_start").put("idx", idx).put("name", name).put("size", size)
                extra?.keys()?.forEach { start.put(it, extra.get(it)) }
                send(start)
                var ok = true
                cr.openInputStream(uri)?.use { ins ->
                    val buf = ByteArray(4 + 1024 * 1024)
                    buf[0] = (idx ushr 24).toByte(); buf[1] = (idx ushr 16).toByte()
                    buf[2] = (idx ushr 8).toByte(); buf[3] = idx.toByte()
                    while (true) {
                        val n = ins.read(buf, 4, buf.size - 4)
                        if (n <= 0) break
                        while (connected && sock.queueSize() > 8_000_000) Thread.sleep(5)   // back-pressure
                        if (!connected || !sendFrame(1, buf, 4 + n)) { ok = false; break }
                    }
                }
                if (ok) { send(JSONObject().put("t", "file_end").put("idx", idx)); toast("Sent $name to Mac") }
                else toast("Transfer interrupted")
            } catch (e: Exception) {
                toast("Couldn't send: ${e.message}")
            } finally { done() }
        }
    }

    // MARK: find my phone ----------------------------------------------------------------------

    private var player: MediaPlayer? = null
    private var savedVol = -1
    private val stopRunnable = Runnable { ring(false) }

    fun ring(on: Boolean) {
        main.post {
            main.removeCallbacks(stopRunnable)
            runCatching { player?.stop(); player?.release() }
            player = null
            val am = app.getSystemService(AudioManager::class.java)
            if (savedVol >= 0) { am.setStreamVolume(AudioManager.STREAM_ALARM, savedVol, 0); savedVol = -1 }
            isRinging = false
            if (on) {
                savedVol = am.getStreamVolume(AudioManager.STREAM_ALARM)
                am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                    ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                player = MediaPlayer().apply {
                    setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    setDataSource(app, uri)
                    isLooping = true
                    prepare(); start()
                }
                isRinging = true
                main.postDelayed(stopRunnable, 60_000)
            }
            notifyState()
        }
    }

    // MARK: discovery (Bonjour / NSD) ----------------------------------------------------------

    private var nsd: NsdManager? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private val infoCallbacks = HashMap<String, NsdManager.ServiceInfoCallback>()
    private val nsdExecutor = Executors.newSingleThreadExecutor()

    private fun addResolved(name: String, host: String, port: Int) {
        main.post {
            discovered[name] = host to port
            notifyState()
            if (paired && !connected && !connecting && name == macName) connectSaved()
        }
    }

    private fun startDiscovery() {
        val m = app.getSystemService(NsdManager::class.java) ?: return
        nsd = m
        val l = object : NsdManager.DiscoveryListener {
            override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) {}
            override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {}
            override fun onDiscoveryStarted(serviceType: String?) {}
            override fun onDiscoveryStopped(serviceType: String?) {}
            override fun onServiceFound(si: NsdServiceInfo) { resolve(m, si) }
            override fun onServiceLost(si: NsdServiceInfo) {
                main.post { discovered.remove(si.serviceName); notifyState() }
                if (Build.VERSION.SDK_INT >= 34) infoCallbacks.remove(si.serviceName)?.let { runCatching { m.unregisterServiceInfoCallback(it) } }
            }
        }
        discoveryListener = l
        m.discoverServices("_parity._tcp", NsdManager.PROTOCOL_DNS_SD, l)
    }

    @Suppress("DEPRECATION")
    private fun resolve(m: NsdManager, si: NsdServiceInfo) {
        if (Build.VERSION.SDK_INT >= 34) {
            val cb = object : NsdManager.ServiceInfoCallback {
                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {}
                override fun onServiceUpdated(info: NsdServiceInfo) {
                    val a = info.hostAddresses.firstOrNull { it is Inet4Address } ?: return
                    addResolved(info.serviceName, a.hostAddress ?: return, info.port)
                }
                override fun onServiceLost() {}
                override fun onServiceInfoCallbackUnregistered() {}
            }
            infoCallbacks.remove(si.serviceName)?.let { runCatching { m.unregisterServiceInfoCallback(it) } }
            infoCallbacks[si.serviceName] = cb
            m.registerServiceInfoCallback(si, nsdExecutor, cb)
        } else {
            m.resolveService(si, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo?, errorCode: Int) {}
                override fun onServiceResolved(info: NsdServiceInfo) {
                    val h = info.host as? Inet4Address ?: return
                    addResolved(info.serviceName, h.hostAddress ?: return, info.port)
                }
            })
        }
    }

    private fun stopDiscovery() {
        val m = nsd ?: return
        discoveryListener?.let { runCatching { m.stopServiceDiscovery(it) } }
        if (Build.VERSION.SDK_INT >= 34) { infoCallbacks.values.forEach { runCatching { m.unregisterServiceInfoCallback(it) } }; infoCallbacks.clear() }
        discoveryListener = null
    }
}
