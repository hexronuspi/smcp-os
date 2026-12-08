package com.smcp.smcp

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.TriggerEvent
import android.hardware.TriggerEventListener
import android.os.Handler
import android.os.SystemClock
import org.json.JSONObject
import kotlin.math.sqrt

class Th(o: JSONObject) {
    val fallG = o.optDouble("fall_g", 0.35)
    val fallMs = o.optDouble("fall_ms", 200.0)
    val impactG = o.optDouble("impact_g", 3.0)
    val shockG = o.optDouble("shock_g", 6.0)
    val spinRad = o.optDouble("spin_rad", 0.0)
    val speedKmh = o.optDouble("speed_kmh", 0.0)
}

interface MotionSink {
    val th: Th
    fun link(t: String)
    fun fire(reason: String): Boolean
    fun harsh()
    fun wake()
}

class Motion(c: Context, private val h: Handler, private val g: MotionSink) : SensorEventListener {
    private val sm = c.getSystemService(SensorManager::class.java)
    private val wakeAcc = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER, true)
    private val acc = wakeAcc ?: sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val gyro = sm.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
    private val mag = sm.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD)
    private val prs = sm.getDefaultSensor(Sensor.TYPE_PRESSURE)
    private val prox = sm.getDefaultSensor(Sensor.TYPE_PROXIMITY)
    private val light = sm.getDefaultSensor(Sensor.TYPE_LIGHT)
    private val sig = sm.getDefaultSensor(Sensor.TYPE_SIGNIFICANT_MOTION)
    private val trig = object : TriggerEventListener() {
        override fun onTrigger(e: TriggerEvent) { h.post { g.wake() } }
    }
    val hasWake = wakeAcc != null

    private val ring = FloatArray(64)
    private var ri = 0
    private var rn = 0
    private var still = false
    private val a = FloatArray(3)
    private val m = FloatArray(3)
    private val grav = FloatArray(3)
    private var lowSince = 0L
    private var fellAt = 0L
    private var harshSince = 0L
    private var spin = 0
    var lastMove = SystemClock.elapsedRealtime()
    var gPeak = 0f
    var gyPeak = 0f
    var field = 0f; private set
    var hPa = 0f; private set
    var near: Boolean? = null; private set
    var lux = -1f; private set

    private fun reg(s: Sensor?, us: Int, latencyUs: Int) = s?.let { sm.registerListener(this, it, us, latencyUs, h) }

    fun moving() {
        still = false
        sig?.let { sm.cancelTriggerSensor(trig, it) }
        sm.unregisterListener(this)
        reg(acc, 20_000, 2_000_000)
        if (g.th.spinRad > 0) reg(gyro, SensorManager.SENSOR_DELAY_NORMAL, 2_000_000)
        reg(mag, SensorManager.SENSOR_DELAY_NORMAL, 10_000_000)
        reg(prs, SensorManager.SENSOR_DELAY_NORMAL, 10_000_000)
    }

    fun still() {
        still = true
        sm.unregisterListener(this)
        if (wakeAcc != null) reg(wakeAcc, 20_000, 5_000_000) else sig?.let { sm.requestTriggerSensor(trig, it) }
    }

    fun stop() {
        sm.unregisterListener(this)
        sig?.let { sm.cancelTriggerSensor(trig, it) }
    }

    fun probe() {
        reg(prox, SensorManager.SENSOR_DELAY_NORMAL, 0)
        reg(light, SensorManager.SENSOR_DELAY_NORMAL, 0)
    }

    fun stats(): Triple<Float, Float, Boolean> {
        if (rn < 2) return Triple(gPeak, 0f, false)
        var mean = 0f
        for (i in 0 until rn) mean += ring[i]
        mean /= rn
        var v = 0f
        for (i in 0 until rn) v += (ring[i] - mean) * (ring[i] - mean)
        v /= rn
        return Triple(gPeak, v, v > 0.02f)
    }

    fun azimuth(): Int? {
        val r = FloatArray(9)
        if (!SensorManager.getRotationMatrix(r, null, a, m)) return null
        val o = SensorManager.getOrientation(r, FloatArray(3))
        return ((Math.toDegrees(o[0].toDouble()) + 360) % 360).toInt()
    }

    override fun onAccuracyChanged(s: Sensor?, acc: Int) {}

    override fun onSensorChanged(e: SensorEvent) {
        val v = e.values
        when (e.sensor.type) {
            Sensor.TYPE_ACCELEROMETER -> onAcc(e.timestamp / 1_000_000, v)
            Sensor.TYPE_GYROSCOPE -> {
                val w = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
                if (w > gyPeak) gyPeak = w
                spin = if (g.th.spinRad > 0 && w > g.th.spinRad) spin + 1 else 0
                if (spin >= 5) g.fire("Violent movement detected")
            }
            Sensor.TYPE_MAGNETIC_FIELD -> {
                v.copyInto(m, 0, 0, 3)
                field = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
            }
            Sensor.TYPE_PRESSURE -> hPa = v[0]
            Sensor.TYPE_PROXIMITY -> {
                near = v[0] < e.sensor.maximumRange
                sm.unregisterListener(this, e.sensor)
            }
            Sensor.TYPE_LIGHT -> {
                lux = v[0]
                sm.unregisterListener(this, e.sensor)
            }
        }
    }

    private fun onAcc(t: Long, v: FloatArray) {
        v.copyInto(a, 0, 0, 3)
        val gm = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]) / 9.81f
        if (grav[0] == 0f && grav[1] == 0f && grav[2] == 0f) v.copyInto(grav, 0, 0, 3)
        var lin = 0f
        for (i in 0..2) {
            grav[i] = grav[i] * 0.9f + v[i] * 0.1f
            lin += (v[i] - grav[i]) * (v[i] - grav[i])
        }
        if (sqrt(lin) / 9.81f > 0.4f) {
            if (harshSince == 0L) harshSince = t else if (t - harshSince >= 300) { harshSince = 0; g.harsh() }
        } else harshSince = 0
        ring[ri] = gm
        ri = (ri + 1) % ring.size
        if (rn < ring.size) rn++
        if (gm > gPeak) gPeak = gm
        if (ri % 32 == 0 && stats().third) {
            lastMove = SystemClock.elapsedRealtime()
            if (still) g.wake()
        }
        val th = g.th
        if (gm < th.fallG) {
            if (lowSince == 0L) lowSince = t
            if (fellAt == 0L && t - lowSince >= th.fallMs) {
                fellAt = t
                g.link("fall")
            }
        } else lowSince = 0
        if (fellAt != 0L && gm > th.impactG) {
            fellAt = 0
            if (!g.fire("Possible fall detected")) g.link("cancel")
        } else if (fellAt != 0L && lowSince == 0L && t - fellAt > 1500) {
            fellAt = 0
            g.link("cancel")
        } else if (fellAt == 0L && th.shockG > 0 && gm > th.shockG) {
            g.fire("Strong shock / impact detected")
        }
    }
}
