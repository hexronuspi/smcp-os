package com.smcp.smcp

import android.Manifest
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothAdapter
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationManager
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.telephony.TelephonyManager
import android.util.Base64
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import com.google.android.gms.location.ActivityRecognition
import com.google.android.gms.location.ActivityTransition
import com.google.android.gms.location.ActivityTransitionRequest
import com.google.android.gms.location.DetectedActivity
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

@SuppressLint("MissingPermission")
class GuardService : Service(), MotionSink {
    companion object {
        @Volatile var instance: GuardService? = null
        private const val NID = 7788
        private const val IDLE_MS = 15 * 60_000L
        private val JSON = "application/json".toMediaType()

        fun start(c: Context) {
            if (!GuardConfig.enabled(c)) return
            try { ContextCompat.startForegroundService(c, Intent(c, GuardService::class.java)) } catch (_: Exception) {}
        }
    }

    private val ht = HandlerThread("guard").apply { start() }
    private val h = Handler(ht.looper)
    private val io = Executors.newSingleThreadExecutor()
    private lateinit var cfg: GuardConfig
    private lateinit var store: GuardStore
    private lateinit var link: GuardLink
    private lateinit var radio: Radio
    private lateinit var motion: Motion
    private val http = OkHttpClient.Builder().connectTimeout(10, TimeUnit.SECONDS).readTimeout(15, TimeUnit.SECONDS).build()
    private val fused by lazy { LocationServices.getFusedLocationProviderClient(this) }
    private val prefs by lazy { getSharedPreferences("smcp_guard_th", Context.MODE_PRIVATE) }
    private val wl by lazy {
        getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "smcp:guard").apply { setReferenceCounted(false) }
    }
    override var th = Th(JSONObject())
    private var ready = false
    private var still = false

    private var bat = -1; private var chg = false; private var src = "none"; private var temp = 0.0; private var volt = 0
    private var health = "?"; private var net = "none"; private var wifi = ""; private var bss = ""; private var wrssi = 0
    private var scr = true; private var air = 0; private var bt = 0; private var ring = -1; private var locoff = false
    private var unl = 0; private var sot = 0L; private var scrOnAt = SystemClock.elapsedRealtime(); private var day = 0L
    private var act = "?"; @Volatile private var rtt = -1L
    private var fix: Location? = null
    private var clLat = Double.NaN; private var clLon = Double.NaN; private var clStart = 0L; private var ground = Float.NaN
    private var lastState = ""; private var lastStored = 0L; private var lastCells = 0L; private var lastCellKey = ""
    private var lastFlush = 0L
    private val cool = HashMap<String, Long>()
    private val active = HashSet<String>()

    private val locCb = object : LocationCallback() {
        override fun onLocationResult(r: LocationResult) {
            val l = r.lastLocation ?: return
            fix = l
            if (l.hasSpeed() && l.speed > 1.5f) motion.lastMove = SystemClock.elapsedRealtime()
            link.kick()
            idle()
            sample()
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            idle()
            sample()
            if (!still) h.postDelayed(this, 30_000)
        }
    }

    private val rx = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.action) {
                Intent.ACTION_BATTERY_CHANGED -> {
                    bat = i.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) * 100 / i.getIntExtra(BatteryManager.EXTRA_SCALE, 100).coerceAtLeast(1)
                    chg = i.getIntExtra(BatteryManager.EXTRA_STATUS, 0).let { it == BatteryManager.BATTERY_STATUS_CHARGING || it == BatteryManager.BATTERY_STATUS_FULL }
                    temp = i.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) / 10.0
                    volt = i.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0)
                    health = when (i.getIntExtra(BatteryManager.EXTRA_HEALTH, 0)) {
                        BatteryManager.BATTERY_HEALTH_GOOD -> "good"
                        BatteryManager.BATTERY_HEALTH_OVERHEAT -> "overheat"
                        BatteryManager.BATTERY_HEALTH_DEAD -> "dead"
                        BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> "overvolt"
                        BatteryManager.BATTERY_HEALTH_COLD -> "cold"
                        else -> "?"
                    }
                    src = when (i.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)) {
                        BatteryManager.BATTERY_PLUGGED_AC -> "ac"
                        BatteryManager.BATTERY_PLUGGED_USB -> "usb"
                        BatteryManager.BATTERY_PLUGGED_WIRELESS -> "wireless"
                        else -> "none"
                    }
                }
                Intent.ACTION_SCREEN_ON -> { rollDay(); scr = true; scrOnAt = SystemClock.elapsedRealtime() }
                Intent.ACTION_SCREEN_OFF -> { rollDay(); if (scr) sot += SystemClock.elapsedRealtime() - scrOnAt; scr = false }
                Intent.ACTION_USER_PRESENT -> { rollDay(); unl++ }
                Intent.ACTION_AIRPLANE_MODE_CHANGED -> air = airplane()
                BluetoothAdapter.ACTION_STATE_CHANGED -> bt = if (i.getIntExtra(BluetoothAdapter.EXTRA_STATE, 0) == BluetoothAdapter.STATE_ON) 1 else 0
                AudioManager.RINGER_MODE_CHANGED_ACTION -> ring = i.getIntExtra(AudioManager.EXTRA_RINGER_MODE, -1)
                LocationManager.PROVIDERS_CHANGED_ACTION -> locoff = !LocationManagerCompat.isLocationEnabled(getSystemService(LocationManager::class.java))
                else -> radio.sims()
            }
            sample()
        }
    }

    private val netCb = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(n: Network) {
            link.kick()
            io.execute { drainEm(); flush() }
        }

        @Suppress("DEPRECATION")
        override fun onCapabilitiesChanged(n: Network, caps: NetworkCapabilities) {
            net = when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
                else -> "other"
            }
            if (net == "wifi") try {
                val w = applicationContext.getSystemService(WifiManager::class.java).connectionInfo
                wifi = (w.ssid ?: "").replace("\"", "").let { if (it == "<unknown ssid>") "" else it }
                bss = w.bssid ?: ""
                wrssi = w.rssi
            } catch (_: Exception) {} else { wifi = ""; bss = ""; wrssi = 0 }
            sample()
        }

        override fun onLost(n: Network) {
            net = "none"
            sample()
        }
    }

    override fun onBind(i: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) nm.createNotificationChannel(NotificationChannel("smcp_safety", "Safety collection", NotificationManager.IMPORTANCE_LOW))
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE)
        }
        val n = NotificationCompat.Builder(this, "smcp_safety").setSmallIcon(applicationInfo.icon)
            .setContentTitle("SMCP safety collection").setContentText("Active — turn off in Settings to stop")
            .setOngoing(true).setContentIntent(open).build()
        try {
            ServiceCompat.startForeground(this, NID, n, if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0)
        } catch (_: Exception) {
            stopSelf()
            return
        }
        h.post { init() }
    }

    override fun onStartCommand(i: Intent?, flags: Int, id: Int) = START_STICKY

    private fun init() {
        cfg = GuardConfig.load(this) ?: return stopSelf()
        store = GuardStore(this)
        io.execute { store.migrate(); drainEm(); flush() }
        prefs.getString("th", null)?.let { th = Th(JSONObject(it)) }
        link = GuardLink(http, cfg, h) {
            th = Th(it)
            prefs.edit().putString("th", it.toString()).apply()
            if (!still) motion.moving()
            io.execute { drainEm() }
        }
        link.connect()
        motion = Motion(this, h, this)
        radio = Radio(this, h) { sample() }
        air = airplane()
        locoff = !LocationManagerCompat.isLocationEnabled(getSystemService(LocationManager::class.java))
        bt = try { if (getSystemService(android.bluetooth.BluetoothManager::class.java).adapter?.isEnabled == true) 1 else 0 } catch (_: Exception) { 0 }
        ring = getSystemService(AudioManager::class.java).ringerMode
        scr = getSystemService(PowerManager::class.java).isInteractive
        rollDay()
        ready = true
        radio.start()
        ContextCompat.registerReceiver(this, rx, IntentFilter().apply {
            listOf(Intent.ACTION_BATTERY_CHANGED, Intent.ACTION_SCREEN_ON, Intent.ACTION_SCREEN_OFF, Intent.ACTION_USER_PRESENT,
                Intent.ACTION_AIRPLANE_MODE_CHANGED, BluetoothAdapter.ACTION_STATE_CHANGED, AudioManager.RINGER_MODE_CHANGED_ACTION,
                LocationManager.PROVIDERS_CHANGED_ACTION, "android.intent.action.SIM_STATE_CHANGED",
                TelephonyManager.ACTION_SUBSCRIPTION_CARRIER_IDENTITY_CHANGED).forEach(::addAction)
        }, null, h, ContextCompat.RECEIVER_NOT_EXPORTED)
        getSystemService(ConnectivityManager::class.java).run {
            if (Build.VERSION.SDK_INT >= 26) registerDefaultNetworkCallback(netCb, h) else registerDefaultNetworkCallback(netCb)
        }
        try {
            val req = ActivityTransitionRequest(listOf(DetectedActivity.STILL, DetectedActivity.WALKING, DetectedActivity.RUNNING,
                DetectedActivity.ON_BICYCLE, DetectedActivity.IN_VEHICLE).map {
                ActivityTransition.Builder().setActivityType(it).setActivityTransition(ActivityTransition.ACTIVITY_TRANSITION_ENTER).build()
            })
            ActivityRecognition.getClient(this).requestActivityTransitionUpdates(req, GuardReceiver.pi(this, GuardReceiver.AR, true))
        } catch (_: Exception) {}
        GuardReceiver.schedule(this)
        moving()
    }

    override fun onDestroy() {
        instance = null
        h.post {
            if (ready) {
                link.close()
                motion.stop()
                radio.stop()
                fused.removeLocationUpdates(locCb)
                try { unregisterReceiver(rx) } catch (_: Exception) {}
                try { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(netCb) } catch (_: Exception) {}
                try { ActivityRecognition.getClient(this).removeActivityTransitionUpdates(GuardReceiver.pi(this, GuardReceiver.AR, true)) } catch (_: Exception) {}
            }
            if (wl.isHeld) wl.release()
            io.shutdown()
            ht.quitSafely()
        }
        super.onDestroy()
    }

    private fun airplane() = Settings.Global.getInt(contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0)

    private fun rollDay() {
        val d = LocalDate.now().toEpochDay()
        if (d == day) return
        day = d
        unl = 0
        sot = 0
        scrOnAt = SystemClock.elapsedRealtime()
    }

    private fun locate(priority: Int, ms: Long) {
        fused.removeLocationUpdates(locCb)
        try {
            fused.requestLocationUpdates(LocationRequest.Builder(priority, ms).setMinUpdateIntervalMillis(ms / 2).build(), locCb, ht.looper)
        } catch (_: Exception) {}
    }

    private fun moving() {
        still = false
        motion.lastMove = SystemClock.elapsedRealtime()
        motion.moving()
        locate(Priority.PRIORITY_HIGH_ACCURACY, 10_000)
        if (!motion.hasWake) wl.acquire()
        h.removeCallbacks(tick)
        h.postDelayed(tick, 30_000)
        sample()
    }

    private fun goStill() {
        still = true
        h.removeCallbacks(tick)
        motion.still()
        locate(Priority.PRIORITY_BALANCED_POWER_ACCURACY, 300_000)
        if (wl.isHeld) wl.release()
        sample()
    }

    private fun idle() {
        if (!still && SystemClock.elapsedRealtime() - motion.lastMove > IDLE_MS) goStill()
    }

    override fun wake() {
        motion.lastMove = SystemClock.elapsedRealtime()
        if (still) moving()
    }

    fun onActivity(type: Int) = h.post {
        if (!ready) return@post
        act = when (type) {
            DetectedActivity.STILL -> "still"
            DetectedActivity.WALKING -> "walk"
            DetectedActivity.RUNNING -> "run"
            DetectedActivity.ON_BICYCLE -> "bike"
            DetectedActivity.IN_VEHICLE -> "veh"
            else -> "?"
        }
        if (type != DetectedActivity.STILL) wake()
        sample()
    }

    override fun link(t: String) {
        link.send(JSONObject().put("t", t))
    }

    private fun edge(reason: String, on: Boolean) {
        if (!on) active.remove(reason) else if (active.add(reason)) fire(reason)
    }

    private fun cooled(k: String, ms: Long): Boolean {
        val now = SystemClock.elapsedRealtime()
        if (now - (cool[k] ?: -ms) < ms) return false
        cool[k] = now
        return true
    }

    override fun fire(reason: String): Boolean {
        if (!cooled(reason, 45_000)) return false
        if (!link.send(JSONObject().put("t", "alert").put("reason", reason))) {
            val at = Instant.now().toString()
            io.execute { store.emAdd(reason, at); drainEm() }
        }
        event(reason)
        return true
    }

    override fun harsh() {
        if ((act == "veh" || (fix?.speed ?: 0f) > 5f) && cooled("harsh", 30_000)) event("Harsh driving")
    }

    private fun event(reason: String) {
        val s = JSONObject().put("t", Instant.now().toString()).put("evt", reason).put("ax", motion.gPeak.toDouble())
        fix?.let { s.put("lat", it.latitude).put("lon", it.longitude).put("acc", it.accuracy.toDouble()) }
        enqueue(s)
    }

    private fun sample() {
        if (!ready) return
        val now = System.currentTimeMillis()
        val (peak, varc, mov) = motion.stats()
        val l = fix
        val perm = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        edge("SIM card removed", radio.key.contains("|absent|"))
        edge("Airplane mode turned on", air == 1)
        edge("Location turned off", locoff)
        edge("Battery critically low", bat in 0..5 && !chg)
        edge("Fake GPS location detected", l != null && (if (Build.VERSION.SDK_INT >= 31) l.isMock else @Suppress("DEPRECATION") l.isFromMockProvider))
        edge("Overspeed", !still && th.speedKmh > 0 && l != null && l.hasSpeed() && l.speed * 3.6 > th.speedKmh)
        val state = "$bat|$chg|$src|$net|$locoff|$perm|$air|$act|$still|${radio.key}"
        val moved = l != null && (clLat.isNaN() || FloatArray(1).also { Location.distanceBetween(clLat, clLon, l.latitude, l.longitude, it) }[0] > 25)
        val every = if (still) 300_000L else if (mov) 20_000L else 120_000L
        if (!(moved || state != lastState || now - lastStored >= every)) return
        val balt = if (motion.hPa > 0) android.hardware.SensorManager.getAltitude(android.hardware.SensorManager.PRESSURE_STANDARD_ATMOSPHERE, motion.hPa) else Float.NaN
        if (moved) {
            clLat = l!!.latitude
            clLon = l.longitude
            clStart = now
            ground = balt
        }
        if (ground.isNaN()) ground = balt
        rollDay()
        val s = JSONObject().put("t", Instant.ofEpochMilli(now).toString()).put("md", if (still) "s" else "m").put("mov", mov && !still)
            .put("bat", bat).put("chg", chg).put("src", src).put("temp", temp).put("volt", volt).put("health", health)
            .put("net", net).put("scr", if (scr) 1 else 0).put("up", SystemClock.elapsedRealtime() / 1000).put("air", air).put("bt", bt)
            .put("ring", ring).put("act", act).put("unl", unl).put("sot", (sot + if (scr) SystemClock.elapsedRealtime() - scrOnAt else 0) / 1000)
            .put("dwell", if (clStart == 0L) 0 else (now - clStart) / 1000)
        if (net == "wifi") s.put("wifi", wifi).put("bss", bss).put("wrssi", wrssi)
        if (rtt >= 0) s.put("rtt", rtt)
        if (locoff) s.put("locoff", true)
        if (!perm) s.put("locperm", false)
        if (!still) {
            s.put("ax", peak.toDouble()).put("av", varc.toDouble()).put("gx", motion.gyPeak.toDouble()).put("mg", motion.field.toDouble())
            motion.azimuth()?.let { s.put("az", it) }
            motion.near?.let { s.put("pkt", if (it && motion.lux in 0f..10f) 1 else 0) }
            if (motion.lux >= 0) s.put("lux", motion.lux.toDouble())
            if (!balt.isNaN()) {
                val ft = (balt - ground) * 3.28084
                s.put("prs", motion.hPa.toDouble()).put("balt", balt.toDouble()).put("hft", (ft * 10).roundToInt() / 10.0).put("flr", (ft / 10).roundToInt())
            }
            motion.gPeak = 0f
            motion.gyPeak = 0f
            motion.probe()
        }
        l?.let {
            s.put("lat", it.latitude).put("lon", it.longitude).put("acc", it.accuracy.toDouble()).put("alt", it.altitude)
                .put("mock", if (Build.VERSION.SDK_INT >= 31) it.isMock else @Suppress("DEPRECATION") it.isFromMockProvider)
                .put("fix", (now - it.time) / 1000)
            if (!still) s.put("spd", it.speed.toDouble()).put("hdg", it.bearing.toDouble())
        }
        val cells = radio.cellKey != lastCellKey || now - lastCells >= 300_000
        if (cells) {
            lastCellKey = radio.cellKey
            lastCells = now
        }
        radio.into(s, cells)
        lastState = state
        enqueue(s)
    }

    private fun enqueue(s: JSONObject) {
        lastStored = System.currentTimeMillis()
        val at = lastStored
        val blob = Sodium.seal(s.toString().toByteArray(), cfg.adminPub) ?: return
        io.execute {
            store.add(blob, at)
            if (at - lastFlush >= 180_000) flush()
        }
    }

    private fun post(path: String, body: JSONObject): Int = try {
        http.newCall(Request.Builder().url(cfg.url + path).header("x-api-key", cfg.apiKey).header("x-telemetry-token", cfg.token)
            .post(body.toString().toRequestBody(JSON)).build()).execute().use { it.code }
    } catch (_: Exception) {
        -1
    }

    private fun flush() {
        lastFlush = System.currentTimeMillis()
        store.prune(lastFlush)
        while (true) {
            val rows = store.take(200)
            if (rows.isEmpty()) return
            val items = JSONArray()
            rows.forEach {
                items.put(JSONObject().put("enc_blob", Base64.encodeToString(it.blob, Base64.NO_WRAP)).put("nonce", "")
                    .put("captured_at", Instant.ofEpochMilli(it.at).toString()))
            }
            val t0 = SystemClock.elapsedRealtime()
            if (post("/telemetry", JSONObject().put("items", items)) != 201) return
            rtt = SystemClock.elapsedRealtime() - t0
            store.drop(rows.last().id)
            if (rows.size < 200) return
        }
    }

    private fun drainEm() {
        for ((id, r, at) in store.emAll()) {
            if (post("/emergency", JSONObject().put("reason", r).put("at", at)) != 201) return
            store.emDel(id)
        }
    }
}
