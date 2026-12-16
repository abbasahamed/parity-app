package com.parity.android

import android.app.ActivityManager
import android.app.AlarmManager
import android.app.NotificationManager
import android.content.Context.BATTERY_SERVICE
import android.graphics.BitmapFactory
import android.location.Location
import android.location.LocationManager
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Environment
import android.os.PowerManager
import android.os.StatFs
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import android.app.Notification
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.AlarmClock
import android.provider.CallLog
import android.provider.ContactsContract
import android.provider.MediaStore
import android.provider.Telephony
import android.service.notification.StatusBarNotification
import android.telecom.TelecomManager
import android.telephony.SmsManager
import android.telephony.TelephonyManager
import android.util.Base64
import android.util.Size
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream

/** Phone-side data providers. Each op is an RPC handler the Mac can call (see PROTOCOL.md). */
object Sync {
    private lateinit var ctx: Context
    private val main = Handler(Looper.getMainLooper())
    private var installed = false

    fun has(perm: String) = ctx.checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED
    private fun need(perm: String, what: String) { if (!has(perm)) throw SecurityException("Allow $what on your phone") }
    /** Query with a proper LIMIT (Android 11+ rejects "LIMIT" inside the sort order). */
    private fun qLimit(uri: Uri, cols: Array<String>, sel: String?, args: Array<String>?, sortCol: String, limit: Int): android.database.Cursor? {
        val b = Bundle().apply {
            if (sel != null) putString(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION, sel)
            if (args != null) putStringArray(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
            putStringArray(android.content.ContentResolver.QUERY_ARG_SORT_COLUMNS, arrayOf(sortCol))
            putInt(android.content.ContentResolver.QUERY_ARG_SORT_DIRECTION, android.content.ContentResolver.QUERY_SORT_DIRECTION_DESCENDING)
            putInt(android.content.ContentResolver.QUERY_ARG_LIMIT, limit)
        }
        return ctx.contentResolver.query(uri, cols, b, null)
    }

    private fun list(items: List<JSONObject>) = JSONObject().put("items", JSONArray(items))

    fun install(c: Context) {
        ctx = c.applicationContext
        if (installed) return
        installed = true
        trackWifi()
        val h = Bridge.handlers
        h["info"] = { JSONObject().put("name", android.os.Build.MODEL) }
        h["sms.threads"] = { smsThreads(it.optInt("limit", 200)) }
        h["sms.messages"] = { smsMessages(it.getString("thread"), it.optInt("limit", 200)) }
        h["sms.send"] = { smsSend(it.getString("address"), it.getString("body"), it.optString("thread", "")) }
        h["calls.log"] = { callLog(it.optInt("limit", 100)) }
        h["contacts.list"] = { contactsList() }
        h["calls.dial"] = { dial(it.getString("number")) }
        h["calls.answer"] = { answer() }
        h["calls.decline"] = { decline() }
        h["media.list"] = { mediaList(it.optLong("before", 0), it.optInt("limit", 100), it.optString("bucket", "")) }
        h["media.albums"] = { mediaAlbums() }
        h["media.thumb"] = { mediaThumb(it.getString("id"), it.optInt("size", 360)) }
        h["media.get"] = { mediaGet(it.getString("id")) }
        h["alarm.next"] = { nextAlarm() }
        h["alarm.set"] = { setAlarm(it.getInt("hour"), it.getInt("minute"), it.optString("label")) }
        h["timer.set"] = { setTimer(it.getInt("seconds"), it.optString("label")) }
        h["contact.photo"] = { contactPhoto(it.getString("address")) }
        h["mms.part"] = { mmsPart(it.getString("id"), it.optInt("size", 720)) }
        h["status"] = { status() }
        h["audio.set"] = { setRinger(it.getString("ringer")) }
        h["dnd.set"] = { setDnd(it.getBoolean("on")) }
        h["loc.get"] = { location() }
        h["perm.open"] = { openApp() }

        registerObservers()
        Bridge.readyHooks.add { pushState() }
    }

    /** Called when the Mac (re)connects: push fresh alarm + call state. */
    private fun pushState() {
        runCatching { Bridge.send(nextAlarm().put("t", "alarm.next")) }
    }

    // ───────────────────────── contacts ─────────────────────────

    private val nameCache = HashMap<String, String>()
    fun contactName(number: String): String {
        if (number.isBlank() || !has(android.Manifest.permission.READ_CONTACTS)) return ""
        nameCache[number]?.let { return it }
        var name = ""
        runCatching {
            val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
            ctx.contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) name = it.getString(0) ?: "" }
        }
        nameCache[number] = name
        return name
    }

    // ───────────────────────── SMS / MMS ─────────────────────────

    private fun smsRow(c: android.database.Cursor): JSONObject {
        val addr = c.getString(c.getColumnIndexOrThrow("address")) ?: ""
        return JSONObject().put("id", "s" + c.getLong(c.getColumnIndexOrThrow("_id")))
            .put("thread", c.getLong(c.getColumnIndexOrThrow("thread_id")).toString())
            .put("address", addr).put("name", contactName(addr))
            .put("sender", if (c.getInt(c.getColumnIndexOrThrow("type")) != Telephony.Sms.MESSAGE_TYPE_INBOX) "" else contactName(addr).ifEmpty { addr })
            .put("body", c.getString(c.getColumnIndexOrThrow("body")) ?: "")
            .put("date", c.getLong(c.getColumnIndexOrThrow("date")))
            .put("out", c.getInt(c.getColumnIndexOrThrow("type")) != Telephony.Sms.MESSAGE_TYPE_INBOX)
            .put("read", c.getInt(c.getColumnIndexOrThrow("read")) == 1)
            .put("mms", false)
    }

    private val smsCols = arrayOf("_id", "thread_id", "address", "body", "date", "type", "read")

    private fun smsThreads(limit: Int): JSONObject {
        need(android.Manifest.permission.READ_SMS, "SMS access")
        val threads = LinkedHashMap<String, JSONObject>()
        val unread = HashMap<String, Int>()
        qLimit(Telephony.Sms.CONTENT_URI, smsCols, null, null, "date", 3000)?.use { c ->
            while (c.moveToNext()) {
                val m = smsRow(c)
                val t = m.getString("thread")
                if (!m.getBoolean("read") && !m.getBoolean("out")) unread[t] = (unread[t] ?: 0) + 1
                if (!threads.containsKey(t) && threads.size < limit)
                    threads[t] = JSONObject().put("id", t).put("address", m.getString("address")).put("name", m.getString("name"))
                        .put("snippet", (if (m.getBoolean("out")) "You: " else "") + m.getString("body")).put("date", m.getLong("date"))
            }
        }
        // MMS-only conversations and newer MMS in existing ones (also finds group chats: an MMS addressed to several people)
        val people = HashMap<String, List<String>>()
        runCatching {
            qLimit(Telephony.Mms.CONTENT_URI, arrayOf("_id", "thread_id", "date", "msg_box"), null, null, "date", 300)?.use { c ->
                while (c.moveToNext()) {
                    val t = c.getLong(1).toString(); val date = c.getLong(2) * 1000
                    if (!people.containsKey(t)) people[t] = mmsPeople(c.getLong(0))
                    val existing = threads[t]
                    if (existing == null || existing.getLong("date") < date) {
                        val id = c.getLong(0)
                        val addr = mmsAddress(id, c.getInt(3) == 2)
                        val text = mmsText(id)
                        threads[t] = JSONObject().put("id", t).put("address", addr).put("name", contactName(addr))
                            .put("snippet", (if (c.getInt(3) == 2) "You: " else "") + text.ifEmpty { "📷 Media message" }).put("date", date)
                    }
                }
            }
        }
        groups.clear()
        val out = threads.values.sortedByDescending { it.getLong("date") }.onEach {
            val t = it.getString("id")
            it.put("unread", unread[t] ?: 0)
            val ps = people[t]
            if (ps != null && ps.size > 1) {
                groups[t] = ps
                it.put("address", ps[0])
                it.put("participants", JSONArray(ps.map { a -> JSONObject().put("address", a).put("name", contactName(a)) }))
            }
        }
        return list(out)
    }

    /** thread id -> all other participants of a group chat */
    private val groups = java.util.concurrent.ConcurrentHashMap<String, List<String>>()

    private val ownDigits: String by lazy {
        runCatching {
            if (has(android.Manifest.permission.READ_PHONE_NUMBERS) || has(android.Manifest.permission.READ_PHONE_STATE))
                ctx.getSystemService(TelephonyManager::class.java).line1Number?.filter { it.isDigit() }?.takeLast(9) ?: ""
            else ""
        }.getOrDefault("")
    }
    private fun isMe(a: String) = ownDigits.length >= 7 && a.filter { it.isDigit() }.endsWith(ownDigits)

    /** Everyone on an MMS (sender, to, cc) except this phone. More than one other person = group chat. */
    private fun mmsPeople(id: Long): List<String> {
        val set = LinkedHashSet<String>()
        runCatching {
            ctx.contentResolver.query(Uri.parse("content://mms/$id/addr"), arrayOf("address", "type"), null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val a = c.getString(0) ?: continue
                    if (a == "insert-address-token" || isMe(a) || !a.any { it.isDigit() }) continue
                    set.add(a)
                }
            }
        }
        return set.toList()
    }

    private fun mmsAddress(id: Long, outgoing: Boolean): String {
        var best = ""
        runCatching {
            ctx.contentResolver.query(Uri.parse("content://mms/$id/addr"), arrayOf("address", "type"), null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val a = c.getString(0) ?: continue
                    if (a == "insert-address-token") continue
                    val type = c.getInt(1)             // 137 = from, 151 = to
                    if ((outgoing && type == 151) || (!outgoing && type == 137)) return a
                    if (best.isEmpty()) best = a
                }
            }
        }
        return best
    }

    private fun mmsText(id: Long): String {
        val sb = StringBuilder()
        runCatching {
            ctx.contentResolver.query(Uri.parse("content://mms/part"), arrayOf("ct", "text"), "mid=$id", null, null)?.use { c ->
                while (c.moveToNext()) if (c.getString(0) == "text/plain") sb.append(c.getString(1) ?: "")
            }
        }
        return sb.toString()
    }

    /** Pictures and videos attached to an MMS: [{id, ct}] */
    private fun mmsParts(id: Long): JSONArray {
        val a = JSONArray()
        runCatching {
            ctx.contentResolver.query(Uri.parse("content://mms/part"), arrayOf("_id", "ct"), "mid=$id", null, null)?.use { c ->
                while (c.moveToNext()) {
                    val ct = c.getString(1) ?: continue
                    if (ct.startsWith("image/") || ct.startsWith("video/")) a.put(JSONObject().put("id", c.getLong(0).toString()).put("ct", ct))
                }
            }
        }
        return a
    }

    private fun mmsPart(id: String, size: Int): JSONObject {
        need(android.Manifest.permission.READ_SMS, "SMS access")
        val pid = id.toLongOrNull() ?: throw IllegalArgumentException("Bad part id")
        val uri = Uri.parse("content://mms/part/$pid")
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        ctx.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= size) sample *= 2
        val bmp = ctx.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample }) }
            ?: throw IllegalStateException("Couldn't read the picture")
        val bos = ByteArrayOutputStream(); bmp.compress(Bitmap.CompressFormat.JPEG, 85, bos)
        return JSONObject().put("jpg", Base64.encodeToString(bos.toByteArray(), Base64.NO_WRAP))
    }

    private fun smsMessages(thread: String, limit: Int): JSONObject {
        need(android.Manifest.permission.READ_SMS, "SMS access")
        val out = ArrayList<JSONObject>()
        qLimit(Telephony.Sms.CONTENT_URI, smsCols, "thread_id=?", arrayOf(thread), "date", limit)?.use { c ->
            while (c.moveToNext()) out.add(smsRow(c))
        }
        runCatching {
            qLimit(Telephony.Mms.CONTENT_URI, arrayOf("_id", "date", "msg_box"), "thread_id=?", arrayOf(thread), "date", 100)?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getLong(0); val outgoing = c.getInt(2) == 2
                    val addr = mmsAddress(id, outgoing)
                    out.add(JSONObject().put("id", "m$id").put("thread", thread).put("address", addr).put("body", mmsText(id))
                        .put("sender", if (outgoing) "" else contactName(addr).ifEmpty { addr })
                        .put("parts", mmsParts(id))
                        .put("date", c.getLong(1) * 1000).put("out", outgoing).put("mms", true))
                }
            }
        }
        // messages this app sent through SmsManager (Android doesn't let non-default apps write them to the provider)
        SentLog.forThread(thread).forEach { out.add(it) }
        val sorted = out.sortedByDescending { it.getLong("date") }.take(limit)
        return list(sorted)
    }

    private fun smsSend(address: String, body: String, thread: String): JSONObject {
        need(android.Manifest.permission.SEND_SMS, "sending SMS")
        val people = if (thread.isNotEmpty()) groups[thread] else null
        if (people != null && people.size > 1) {
            // A group chat: sending to each person separately would split it, so only reply through the chat's own notification.
            if (NotifReplies.replyGroup(people.map { contactName(it) }.filter { it.isNotEmpty() } + people, body)) {
                return JSONObject().put("ok", true).put("via", "group")
            }
            throw IllegalStateException("Group chats can be answered from here only while the chat's notification is on your phone. Reply in Google Messages.")
        }
        // RCS conversations: reply through the Google Messages notification when one is open
        if (NotifReplies.reply(address, contactName(address), body)) {
            SentLog.add(threadFor(address), address, body); return JSONObject().put("ok", true).put("via", "rcs")
        }
        val sm = ctx.getSystemService(SmsManager::class.java)
        sm.sendMultipartTextMessage(address, null, sm.divideMessage(body), null, null)
        SentLog.add(threadFor(address), address, body)
        return JSONObject().put("ok", true).put("via", "sms")
    }

    private fun threadFor(address: String): String =
        runCatching { Telephony.Threads.getOrCreateThreadId(ctx, address).toString() }.getOrDefault(address)

    // ───────────────────────── contact photos ─────────────────────────

    private fun contactPhoto(address: String): JSONObject {
        if (!has(android.Manifest.permission.READ_CONTACTS)) return JSONObject().put("jpg", "")
        var photo: Uri? = null
        runCatching {
            val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(address))
            ctx.contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.PHOTO_THUMBNAIL_URI), null, null, null)?.use {
                if (it.moveToFirst()) photo = it.getString(0)?.let(Uri::parse)
            }
        }
        val u = photo ?: return JSONObject().put("jpg", "")
        val bmp = runCatching { ctx.contentResolver.openInputStream(u)?.use { BitmapFactory.decodeStream(it) } }.getOrNull() ?: return JSONObject().put("jpg", "")
        val bos = ByteArrayOutputStream(); bmp.compress(Bitmap.CompressFormat.JPEG, 88, bos)
        return JSONObject().put("jpg", Base64.encodeToString(bos.toByteArray(), Base64.NO_WRAP))
    }

    // ───────────────────────── phone status, sound, find my phone ─────────────────────────

    private fun status(): JSONObject {
        val o = JSONObject()
        val b = ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        if (b != null) {
            val lvl = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1); val scale = b.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
            val st = b.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
            o.put("battery", if (lvl >= 0) lvl * 100 / scale else 0)
            o.put("charging", st == BatteryManager.BATTERY_STATUS_CHARGING || st == BatteryManager.BATTERY_STATUS_FULL)
            o.put("temp", b.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) / 10.0)
        }
        val cm = ctx.getSystemService(ConnectivityManager::class.java)
        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
        val net = when {
            caps == null -> "none"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cell"
            else -> "other"
        }
        o.put("net", net)
        if (net == "wifi") runCatching {
            trackWifi(); grabWifi(caps)
            @Suppress("DEPRECATION") val info = ctx.applicationContext.getSystemService(WifiManager::class.java).connectionInfo
            val legacy = info.ssid?.trim('"') ?: ""
            val ssid = wifiSsid.ifEmpty { if (legacy == "<unknown ssid>") "" else legacy }
            val rssi = if (wifiRssi > -127) wifiRssi else info.rssi
            o.put("wifi", ssid)
            o.put("wifiLevel", if (android.os.Build.VERSION.SDK_INT >= 30) ctx.getSystemService(WifiManager::class.java).calculateSignalLevel(rssi) else WifiManager.calculateSignalLevel(rssi, 5))
            o.put("wifiRssi", rssi)
            o.put("wifiHidden", ssid.isEmpty())
        }
        val fs = StatFs(Environment.getDataDirectory().path)
        o.put("storageFree", fs.availableBytes).put("storageTotal", fs.totalBytes)
        val mi = ActivityManager.MemoryInfo(); ctx.getSystemService(ActivityManager::class.java).getMemoryInfo(mi)
        o.put("ramFree", mi.availMem).put("ramTotal", mi.totalMem)
        val am = ctx.getSystemService(AudioManager::class.java)
        o.put("ringer", when (am.ringerMode) { AudioManager.RINGER_MODE_SILENT -> "silent"; AudioManager.RINGER_MODE_VIBRATE -> "vibrate"; else -> "normal" })
        val nm = ctx.getSystemService(NotificationManager::class.java)
        o.put("dndAccess", nm.isNotificationPolicyAccessGranted)
        o.put("dnd", nm.currentInterruptionFilter.let { it != NotificationManager.INTERRUPTION_FILTER_ALL && it != NotificationManager.INTERRUPTION_FILTER_UNKNOWN })
        o.put("batteryUnrestricted", ctx.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(ctx.packageName))
        o.put("locationOK", has(android.Manifest.permission.ACCESS_FINE_LOCATION) && has(android.Manifest.permission.ACCESS_BACKGROUND_LOCATION))
        return o
    }

    private fun setRinger(mode: String): JSONObject {
        val am = ctx.getSystemService(AudioManager::class.java)
        val want = when (mode) { "silent" -> AudioManager.RINGER_MODE_SILENT; "vibrate" -> AudioManager.RINGER_MODE_VIBRATE; else -> AudioManager.RINGER_MODE_NORMAL }
        try { am.ringerMode = want } catch (_: SecurityException) {
            throw SecurityException("Allow Do not disturb access for Parity on your phone to change the ringer")
        }
        if (am.ringerMode != want) throw SecurityException("Allow Do not disturb access for Parity on your phone to change the ringer")
        return JSONObject().put("ok", true)
    }

    private fun setDnd(on: Boolean): JSONObject {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        if (!nm.isNotificationPolicyAccessGranted) throw SecurityException("Allow Do not disturb access for Parity on your phone")
        nm.setInterruptionFilter(if (on) NotificationManager.INTERRUPTION_FILTER_PRIORITY else NotificationManager.INTERRUPTION_FILTER_ALL)
        return JSONObject().put("ok", true)
    }

    @Suppress("DEPRECATION")
    private fun location(): JSONObject {
        if (!has(android.Manifest.permission.ACCESS_FINE_LOCATION)) throw SecurityException("Allow location access on your phone (all the time)")
        val lm = ctx.getSystemService(LocationManager::class.java)
        var best: Location? = null
        val provider = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.FUSED_PROVIDER).firstOrNull { runCatching { lm.isProviderEnabled(it) }.getOrDefault(false) }
            ?: throw IllegalStateException("Turn on Location on your phone")
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            val latch = CountDownLatch(1)
            runCatching { lm.getCurrentLocation(provider, null, ctx.mainExecutor) { l -> best = l; latch.countDown() } }
            latch.await(20, TimeUnit.SECONDS)
        }
        if (best == null) best = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)
            .mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
        val l = best ?: throw IllegalStateException("Couldn't get a location fix. Try near a window.")
        return JSONObject().put("lat", l.latitude).put("lon", l.longitude).put("acc", l.accuracy.toDouble()).put("time", l.time)
    }

    private fun openApp(): JSONObject {
        launch(Intent(ctx, MainActivity::class.java))
        return JSONObject().put("ok", true)
    }

    // ───────────────────────── calls ─────────────────────────

    private fun callType(t: Int) = when (t) {
        CallLog.Calls.INCOMING_TYPE -> "in"
        CallLog.Calls.OUTGOING_TYPE -> "out"
        CallLog.Calls.MISSED_TYPE -> "missed"
        CallLog.Calls.REJECTED_TYPE, CallLog.Calls.BLOCKED_TYPE -> "rejected"
        CallLog.Calls.VOICEMAIL_TYPE -> "voicemail"
        else -> "in"
    }

    private fun callLog(limit: Int): JSONObject {
        need(android.Manifest.permission.READ_CALL_LOG, "call log access")
        val out = ArrayList<JSONObject>()
        qLimit(CallLog.Calls.CONTENT_URI, arrayOf(CallLog.Calls._ID, CallLog.Calls.NUMBER, CallLog.Calls.CACHED_NAME, CallLog.Calls.TYPE, CallLog.Calls.DATE, CallLog.Calls.DURATION), null, null, CallLog.Calls.DATE, limit)?.use { c ->
            while (c.moveToNext()) {
                val num = c.getString(1) ?: ""
                out.add(JSONObject().put("id", c.getLong(0).toString()).put("number", num)
                    .put("name", c.getString(2)?.takeIf { it.isNotBlank() } ?: contactName(num))
                    .put("type", callType(c.getInt(3))).put("date", c.getLong(4)).put("duration", c.getInt(5)))
            }
        }
        return list(out)
    }

    /** Every contact that has a phone number (one row per number), sorted by name. */
    private fun contactsList(): JSONObject {
        need(android.Manifest.permission.READ_CONTACTS, "contacts access")
        val out = ArrayList<JSONObject>(); val seen = HashSet<String>()
        val P = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        ctx.contentResolver.query(P, arrayOf(ContactsContract.CommonDataKinds.Phone.CONTACT_ID, ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME, ContactsContract.CommonDataKinds.Phone.NUMBER),
            null, null, ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " COLLATE NOCASE ASC")?.use { c ->
            while (c.moveToNext() && out.size < 5000) {
                val num = c.getString(2) ?: continue
                val key = (c.getLong(0).toString()) + "|" + num.filter { it.isDigit() }.takeLast(9)
                if (!seen.add(key)) continue
                out.add(JSONObject().put("id", c.getLong(0).toString()).put("name", c.getString(1) ?: "").put("number", num))
            }
        }
        return list(out)
    }

    private fun dial(number: String): JSONObject {
        need(android.Manifest.permission.CALL_PHONE, "phone calls")
        ctx.getSystemService(TelecomManager::class.java).placeCall(Uri.fromParts("tel", number, null), Bundle())
        return JSONObject().put("ok", true)
    }
    private fun answer(): JSONObject {
        need(android.Manifest.permission.ANSWER_PHONE_CALLS, "answering calls")
        ctx.getSystemService(TelecomManager::class.java).acceptRingingCall(); return JSONObject().put("ok", true)
    }
    private fun decline(): JSONObject {
        need(android.Manifest.permission.ANSWER_PHONE_CALLS, "ending calls")
        ctx.getSystemService(TelecomManager::class.java).endCall(); return JSONObject().put("ok", true)
    }

    private var lastNumber = ""
    private var wasRinging = false
    private val phoneReceiver = object : BroadcastReceiver() {
        @Suppress("DEPRECATION")
        override fun onReceive(c: Context, i: Intent) {
            val st = i.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
            val number = i.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)
            val state = when (st) { TelephonyManager.EXTRA_STATE_RINGING -> "ringing"; TelephonyManager.EXTRA_STATE_OFFHOOK -> "offhook"; else -> "idle" }
            if (state == "ringing") { wasRinging = true; if (!number.isNullOrEmpty()) lastNumber = number }
            else if (!number.isNullOrEmpty()) lastNumber = number
            val incoming = wasRinging
            if (state == "idle") wasRinging = false
            val n = lastNumber
            Thread { Bridge.send(JSONObject().put("t", "call.state").put("state", state).put("number", n)
                .put("name", contactName(n)).put("incoming", incoming)) }.start()
            if (state == "idle") lastNumber = ""
        }
    }

    // ───────────────────────── gallery ─────────────────────────

    private fun mediaUri(id: String): Uri {
        val n = id.substring(1).toLong()
        return if (id[0] == 'v') ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, n)
        else ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, n)
    }

    private fun mediaRow(c: android.database.Cursor): JSONObject {
        val video = c.getInt(c.getColumnIndexOrThrow(MediaStore.Files.FileColumns.MEDIA_TYPE)) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO
        val id = c.getLong(c.getColumnIndexOrThrow("_id"))
        return JSONObject().put("id", (if (video) "v" else "i") + id)
            .put("name", c.getString(c.getColumnIndexOrThrow("_display_name")) ?: "media")
            .put("date", c.getLong(c.getColumnIndexOrThrow("date_added")) * 1000)
            .put("w", c.getInt(c.getColumnIndexOrThrow("width"))).put("h", c.getInt(c.getColumnIndexOrThrow("height")))
            .put("video", video).put("size", c.getLong(c.getColumnIndexOrThrow("_size")))
            .put("duration", if (video) c.getLong(c.getColumnIndexOrThrow("duration")) / 1000 else 0)
    }

    private fun mediaQuery(selection: String, args: Array<String>, limit: Int): List<JSONObject> {
        val cols = arrayOf("_id", "_display_name", "date_added", "width", "height", "media_type", "_size", "duration")
        val q = Bundle().apply {
            putString(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION, "media_type IN (1,3) AND ($selection)")
            putStringArray(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
            putString(android.content.ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "date_added DESC, _id DESC")
            putInt(android.content.ContentResolver.QUERY_ARG_LIMIT, limit)
        }
        val out = ArrayList<JSONObject>()
        ctx.contentResolver.query(MediaStore.Files.getContentUri("external"), cols, q, null)?.use { while (it.moveToNext()) out.add(mediaRow(it)) }
        return out
    }

    private fun mediaList(beforeMs: Long, limit: Int, bucket: String): JSONObject {
        if (!has(android.Manifest.permission.READ_MEDIA_IMAGES)) throw SecurityException("Allow photo access on your phone")
        val sel = ArrayList<String>(); val args = ArrayList<String>()
        if (beforeMs > 0) { sel.add("date_added < ?"); args.add((beforeMs / 1000).toString()) }
        if (bucket.isNotEmpty()) { sel.add("bucket_id = ?"); args.add(bucket) }
        return list(mediaQuery(if (sel.isEmpty()) "1=1" else sel.joinToString(" AND "), args.toTypedArray(), limit))
    }

    /** Albums = MediaStore buckets (Camera, Screenshots, WhatsApp Images, ...), newest first, with a cover photo. */
    private fun mediaAlbums(): JSONObject {
        if (!has(android.Manifest.permission.READ_MEDIA_IMAGES)) throw SecurityException("Allow photo access on your phone")
        class A(val id: String, val name: String, var count: Int, val cover: String, val date: Long)
        val map = LinkedHashMap<String, A>()
        val cols = arrayOf("_id", "bucket_id", "bucket_display_name", "media_type", "date_added")
        val q = Bundle().apply {
            putString(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION, "media_type IN (1,3)")
            putString(android.content.ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "date_added DESC, _id DESC")
        }
        ctx.contentResolver.query(MediaStore.Files.getContentUri("external"), cols, q, null)?.use { c ->
            while (c.moveToNext()) {
                val b = c.getString(1) ?: continue
                val a = map[b]
                if (a != null) { a.count++; continue }
                val video = c.getInt(3) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO
                map[b] = A(b, c.getString(2) ?: "Other", 1, (if (video) "v" else "i") + c.getLong(0), c.getLong(4))
            }
        }
        return list(map.values.map { JSONObject().put("id", it.id).put("name", it.name).put("count", it.count).put("cover", it.cover).put("date", it.date * 1000) })
    }

    private fun mediaThumb(id: String, size: Int): JSONObject {
        val bmp = ctx.contentResolver.loadThumbnail(mediaUri(id), Size(size, size), null)
        val bos = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.JPEG, 82, bos)
        return JSONObject().put("jpg", Base64.encodeToString(bos.toByteArray(), Base64.NO_WRAP))
    }

    private fun mediaGet(id: String): JSONObject {
        val uri = mediaUri(id)
        var name = "media"
        ctx.contentResolver.query(uri, arrayOf("_display_name"), null, null, null)?.use { if (it.moveToFirst()) name = it.getString(0) }
        Bridge.sendFile(uri, JSONObject().put("cache", true).put("mediaId", id).put("name", "full-$id-$name"))
        return JSONObject().put("ok", true)
    }

    // ───────────────────────── alarms ─────────────────────────

    private fun nextAlarm(): JSONObject {
        val a = ctx.getSystemService(AlarmManager::class.java).nextAlarmClock
        return JSONObject().put("time", a?.triggerTime ?: 0L)
    }

    private fun launch(i: Intent) { i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK); ctx.startActivity(i) }

    private fun setAlarm(hour: Int, minute: Int, label: String): JSONObject {
        launch(Intent(AlarmClock.ACTION_SET_ALARM).putExtra(AlarmClock.EXTRA_HOUR, hour).putExtra(AlarmClock.EXTRA_MINUTES, minute)
            .putExtra(AlarmClock.EXTRA_MESSAGE, label).putExtra(AlarmClock.EXTRA_SKIP_UI, true))
        return JSONObject().put("ok", true)
    }

    private fun setTimer(seconds: Int, label: String): JSONObject {
        launch(Intent(AlarmClock.ACTION_SET_TIMER).putExtra(AlarmClock.EXTRA_LENGTH, seconds)
            .putExtra(AlarmClock.EXTRA_MESSAGE, label).putExtra(AlarmClock.EXTRA_SKIP_UI, true))
        return JSONObject().put("ok", true)
    }

    // ───────────────────────── live updates ─────────────────────────

    private var lastSmsId = 0L
    private var lastMediaAdded = System.currentTimeMillis() / 1000

    private var smsObserving = false
    private var mediaObserving = false
    private var phoneObserving = false

    /** Safe to call repeatedly (e.g. after the user grants a permission). */
    fun permissionsChanged() { if (installed) { registerObservers(); trackWifi() } }

    // Wi-Fi name and signal. Android hides the SSID from plain queries; a callback registered with
    // FLAG_INCLUDE_LOCATION_INFO receives it once location access is granted (and Location is on).
    @Volatile private var wifiSsid = ""
    @Volatile private var wifiRssi = -127
    private var wifiCb: ConnectivityManager.NetworkCallback? = null
    private var wifiTrackedWithLocation = false

    private fun grabWifi(c: NetworkCapabilities?) {
        val wi = c?.transportInfo as? android.net.wifi.WifiInfo ?: return
        val s = wi.ssid?.trim('"') ?: ""
        wifiSsid = if (s == "<unknown ssid>" || s == "0x") "" else s
        wifiRssi = wi.rssi
    }

    private fun trackWifi() {
        val loc = has(android.Manifest.permission.ACCESS_FINE_LOCATION)
        if (wifiCb != null && wifiTrackedWithLocation == loc) return
        val cm = ctx.getSystemService(ConnectivityManager::class.java)
        wifiCb?.let { runCatching { cm.unregisterNetworkCallback(it) } }
        val cb = if (android.os.Build.VERSION.SDK_INT >= 31) object : ConnectivityManager.NetworkCallback(FLAG_INCLUDE_LOCATION_INFO) {
            override fun onCapabilitiesChanged(n: android.net.Network, c: NetworkCapabilities) { grabWifi(c) }
            override fun onLost(n: android.net.Network) { wifiSsid = ""; wifiRssi = -127 }
        } else object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(n: android.net.Network, c: NetworkCapabilities) { grabWifi(c) }
            override fun onLost(n: android.net.Network) { wifiSsid = ""; wifiRssi = -127 }
        }
        runCatching { cm.registerNetworkCallback(android.net.NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build(), cb) }
        wifiCb = cb; wifiTrackedWithLocation = loc
    }

    private fun registerObservers() {
        val cr = ctx.contentResolver
        if (!smsObserving && has(android.Manifest.permission.READ_SMS)) {
            smsObserving = true
            lastSmsId = maxSmsId()
            cr.registerContentObserver(Telephony.Sms.CONTENT_URI, true, object : ContentObserver(main) {
                override fun onChange(selfChange: Boolean) { Thread { newSms() }.start() }
            })
        }
        if (!mediaObserving && has(android.Manifest.permission.READ_MEDIA_IMAGES)) {
            mediaObserving = true
            val tell = Runnable { Bridge.send(JSONObject().put("t", "media.changed")) }
            val obs = object : ContentObserver(main) {
                override fun onChange(selfChange: Boolean) {
                    Thread { newMedia() }.start()
                    // deletions and moves too: tell the Mac once things settle so it can refresh the list and album counts
                    main.removeCallbacks(tell); main.postDelayed(tell, 1200)
                }
            }
            cr.registerContentObserver(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, obs)
            cr.registerContentObserver(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true, obs)
        }
        if (!phoneObserving && has(android.Manifest.permission.READ_PHONE_STATE)) {
            phoneObserving = true
            ctx.registerReceiver(phoneReceiver, IntentFilter(TelephonyManager.ACTION_PHONE_STATE_CHANGED))
            ctx.registerReceiver(object : BroadcastReceiver() {
                override fun onReceive(c: Context, i: Intent) { Thread { Bridge.send(nextAlarm().put("t", "alarm.next")) }.start() }
            }, IntentFilter(AlarmManager.ACTION_NEXT_ALARM_CLOCK_CHANGED))
        }
    }

    private fun maxSmsId(): Long {
        var m = 0L
        runCatching { qLimit(Telephony.Sms.CONTENT_URI, arrayOf("_id"), null, null, "_id", 1)?.use { if (it.moveToFirst()) m = it.getLong(0) } }
        return m
    }

    @Synchronized
    private fun newSms() {
        val fresh = ArrayList<JSONObject>()
        runCatching {
            ctx.contentResolver.query(Telephony.Sms.CONTENT_URI, smsCols, "_id > ?", arrayOf(lastSmsId.toString()), "_id ASC")?.use { c ->
                while (c.moveToNext()) fresh.add(smsRow(c))
            }
        }
        for (m in fresh) {
            lastSmsId = maxOf(lastSmsId, m.getString("id").substring(1).toLong())
            Bridge.send(JSONObject().put("t", "sms.new").put("msg", m).put("name", m.getString("name")))
        }
    }

    @Synchronized
    private fun newMedia() {
        val fresh = mediaQuery("date_added > ?", arrayOf(lastMediaAdded.toString()), 20)
        for (m in fresh.reversed()) {
            lastMediaAdded = maxOf(lastMediaAdded, m.getLong("date") / 1000)
            Bridge.send(JSONObject().put("t", "media.new").put("item", m))
        }
    }

    // ───────────────────────── notification-based messaging (RCS) ─────────────────────────

    fun onNotification(sbn: StatusBarNotification) {
        val n = sbn.notification
        NotifReplies.remember(sbn)
        NotifReplies.rememberAny(sbn)
        if (n.category == Notification.CATEGORY_ALARM && sbn.packageName.contains("clock", true)) {
            val label = n.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
            Bridge.send(JSONObject().put("t", "alarm.ring").put("label", label))
        }
    }
}

/** Messages the Mac sent via SmsManager, so threads on the Mac show them. */
object SentLog {
    private val prefs get() = Bridge.context.getSharedPreferences("sentlog", Context.MODE_PRIVATE)
    private fun all(): JSONArray = JSONArray(prefs.getString("log", "[]"))
    @Synchronized fun add(thread: String, address: String, body: String) {
        val a = all()
        a.put(JSONObject().put("id", "l${System.nanoTime()}").put("thread", thread).put("address", address).put("body", body)
            .put("date", System.currentTimeMillis()).put("out", true).put("mms", false))
        val trimmed = JSONArray(); for (i in maxOf(0, a.length() - 200) until a.length()) trimmed.put(a.get(i))
        prefs.edit().putString("log", trimmed.toString()).apply()
    }
    fun forThread(thread: String): List<JSONObject> {
        val a = all(); val out = ArrayList<JSONObject>()
        for (i in 0 until a.length()) a.getJSONObject(i).takeIf { it.getString("thread") == thread }?.let { out.add(it) }
        return out
    }
}

/** Keeps the latest reply action of each messaging notification so the Mac can answer RCS chats and reply to banners. */
object NotifReplies {
    private class Entry(val title: String, val action: Notification.Action, val time: Long)
    private val entries = HashMap<String, Entry>()
    private val byKey = HashMap<String, Notification.Action>()

    private fun replyAction(n: Notification): Notification.Action? =
        n.actions?.firstOrNull { a -> a.remoteInputs?.isNotEmpty() == true && a.semanticAction == Notification.Action.SEMANTIC_ACTION_REPLY }
            ?: n.actions?.firstOrNull { a -> a.remoteInputs?.isNotEmpty() == true }

    /** Remembers the reply action by notification key. Returns true when the notification can be replied to. */
    fun rememberAny(sbn: StatusBarNotification): Boolean {
        val a = replyAction(sbn.notification) ?: return false
        synchronized(byKey) { byKey[sbn.key] = a; if (byKey.size > 200) byKey.remove(byKey.keys.first()) }
        return true
    }

    fun remember(sbn: StatusBarNotification) {
        val n = sbn.notification
        if (n.category != Notification.CATEGORY_MESSAGE) return
        val reply = replyAction(n) ?: return
        val title = n.extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)?.toString()
            ?: n.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: return
        synchronized(entries) { entries[title.lowercase()] = Entry(title, reply, System.currentTimeMillis()) }
    }

    private fun fire(a: Notification.Action, text: String): Boolean = try {
        val ri = a.remoteInputs
        val i = Intent(); val b = Bundle()
        b.putCharSequence(ri[0].resultKey, text)
        RemoteInput.addResultsToIntent(ri, i, b)
        a.actionIntent.send(Bridge.context, 0, i)
        true
    } catch (_: Exception) { false }

    fun reply(address: String, name: String, text: String): Boolean {
        val e = synchronized(entries) { entries[name.lowercase()] ?: entries[address.lowercase()] } ?: return false
        return fire(e.action, text)
    }

    fun replyKey(key: String, text: String): Boolean {
        val a = synchronized(byKey) { byKey[key] } ?: return false
        return fire(a, text)
    }

    /** Group chat: the notification whose title mentions the members (newest first). */
    fun replyGroup(names: List<String>, text: String): Boolean {
        val e = synchronized(entries) {
            entries.values.filter { en -> names.any { n -> n.isNotBlank() && en.title.contains(n.substringBefore(' '), ignoreCase = true) } }.maxByOrNull { it.time }
        } ?: return false
        return fire(e.action, text)
    }
}
