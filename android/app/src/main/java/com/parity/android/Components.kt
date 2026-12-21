package com.parity.android

import android.app.Activity
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.app.Notification
import android.os.Handler
import android.os.Looper
import android.app.NotificationManager
import java.util.concurrent.atomic.AtomicInteger

/** Foreground service that keeps the Mac connection alive and reports battery. */
class BridgeService : Service() {
    private val battery = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            val lvl = i.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
            val scale = i.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
            val st = i.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
            val charging = st == BatteryManager.BATTERY_STATUS_CHARGING || st == BatteryManager.BATTERY_STATUS_FULL
            if (lvl >= 0) Bridge.battery(lvl * 100 / scale, charging)
        }
    }
    private val handler = Handler(Looper.getMainLooper())
    /** Runs only while connected (or while the app is open). A short grace period rides out Wi-Fi blips; then we stop for good. */
    private var idlePending = false
    private val stopWhenIdle = Runnable { idlePending = false; if (!Bridge.connected && !Bridge.uiVisible) stopSelf() }
    private var lastText = ""
    /** Starts the countdown once and never restarts it: the retry loop updates the status every few seconds and must not keep the service alive. */
    private fun checkIdle() {
        if (Bridge.connected || Bridge.uiVisible) { handler.removeCallbacks(stopWhenIdle); idlePending = false; return }
        if (!idlePending) { idlePending = true; handler.postDelayed(stopWhenIdle, 60_000) }
    }
    private val hook: () -> Unit = {
        // Only touch the notification when its text changed, so a dismissed one does not pop back on every state update.
        if (Bridge.status != lastText) { lastText = Bridge.status; getSystemService(NotificationManager::class.java).notify(1, build()) }
        checkIdle()
    }

    private fun build(): Notification =
        Notification.Builder(this, Bridge.CH_STATUS)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("Parity")
            .setContentText(Bridge.status)
            .setOngoing(true)
            .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
            .build()

    override fun onCreate() {
        super.onCreate()
        Bridge.setup(this)
        Sync.install(this)
        if (Build.VERSION.SDK_INT >= 34) startForeground(1, build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(1, build())
        lastText = Bridge.status
        Bridge.listeners.add(hook)
        Bridge.start()
        checkIdle()
        registerReceiver(battery, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int) = START_NOT_STICKY
    override fun onBind(i: Intent?) = null
    override fun onDestroy() {
        handler.removeCallbacks(stopWhenIdle)
        Bridge.listeners.remove(hook)
        runCatching { unregisterReceiver(battery) }
        Bridge.stop()
        super.onDestroy()
    }

    companion object {
        fun start(ctx: Context) {
            try { ctx.startForegroundService(Intent(ctx, BridgeService::class.java)) } catch (_: Exception) {}
        }
    }
}

/** Mirrors phone notifications to the Mac (user grants access in system settings). */
class NotifListener : NotificationListenerService() {
    companion object { @Volatile var instance: NotifListener? = null }

    override fun onListenerConnected() {
        instance = this
        Bridge.setup(this)   // no background service here: Parity only runs while connected or open
    }
    override fun onListenerDisconnected() { instance = null }
    override fun onNotificationPosted(sbn: StatusBarNotification) { Bridge.setup(this); Bridge.forward(sbn); Sync.onNotification(sbn) }
    override fun onNotificationRemoved(sbn: StatusBarNotification) { Bridge.gone(sbn.key) }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        Bridge.setup(c)      // nothing to start at boot: Parity connects when you open it
    }
}

/** Android's Share sheet target: "Parity / Send to Mac". Stays alive while files stream. */
class ShareActivity : Activity() {
    @Suppress("DEPRECATION")
    private fun uriExtra(): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun uriList(): List<Uri> =
        (if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)) ?: emptyList()

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        Bridge.setup(this)
        val uris = if (intent.action == Intent.ACTION_SEND_MULTIPLE) uriList() else listOfNotNull(uriExtra())
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)

        if (!Bridge.connected) { Bridge.toast("Parity isn't connected. Open Parity to connect to your Mac."); finish(); return }
        if (uris.isEmpty()) {
            if (!text.isNullOrEmpty() && Bridge.sendClip(text)) Bridge.toast("Sent to Mac clipboard")
            finish(); return
        }
        Bridge.toast("Sending ${uris.size} file(s) to Mac…")
        val left = AtomicInteger(uris.size)
        for (u in uris) Bridge.sendFile(u) { if (left.decrementAndGet() == 0) runOnUiThread { finish() } }
    }
}

/** Reads the clipboard while briefly focused (Android blocks background clipboard reads). */
class ClipSendActivity : Activity() {
    private var done = false
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || done) return
        done = true
        Bridge.setup(this)
        val clip = getSystemService(ClipboardManager::class.java).primaryClip
        val item = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)
        val isImage = clip?.description?.hasMimeType("image/*") == true && item?.uri != null
        if (isImage) {
            // images go over as a file the Mac puts on its clipboard
            if (!Bridge.connected) Bridge.toast("Not connected to your Mac")
            else Bridge.sendFile(item!!.uri, org.json.JSONObject().put("clipimg", true).put("silent", true)) { runOnUiThread { Bridge.toast("Image sent to Mac clipboard"); finish() } }
            return
        }
        val text = item?.coerceToText(this)?.toString()
        when {
            text.isNullOrEmpty() -> Bridge.toast("Clipboard is empty")
            Bridge.sendClip(text) -> Bridge.toast("Clipboard sent to Mac")
            else -> Bridge.toast("Not connected to your Mac")
        }
        finish()
    }
}

/** Quick Settings tile: tap to send the phone's clipboard to the Mac. */
class ClipTile : TileService() {
    override fun onStartListening() {
        qsTile?.apply { state = Tile.STATE_INACTIVE; label = "Clipboard to Mac"; updateTile() }
    }
    @Suppress("DEPRECATION")
    override fun onClick() {
        val i = Intent(this, ClipSendActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(PendingIntent.getActivity(this, 0, i, PendingIntent.FLAG_IMMUTABLE))
        else startActivityAndCollapse(i)
    }
}
