package com.smcp.smcp

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.os.Handler
import android.telephony.CellIdentityNr
import android.telephony.CellInfo
import android.telephony.CellInfoGsm
import android.telephony.CellInfoLte
import android.telephony.CellInfoNr
import android.telephony.CellInfoWcdma
import android.telephony.CellSignalStrengthNr
import android.telephony.PhoneStateListener
import android.telephony.ServiceState
import android.telephony.SignalStrength
import android.telephony.TelephonyCallback
import android.telephony.TelephonyDisplayInfo
import android.telephony.TelephonyManager
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executor

@SuppressLint("MissingPermission")
@Suppress("DEPRECATION")
class Radio(c: Context, private val h: Handler, private val onChange: () -> Unit) {
    private val tm = c.getSystemService(TelephonyManager::class.java)
    private val run = Executor { h.post(it) }
    private val cbs = mutableListOf<TelephonyCallback>()
    private var legacy: PhoneStateListener? = null
    private var dataType = 0
    private var override = 0
    var dbm = 0; private set
    var lvl = 0; private set
    var svc = -1; private set
    var call = 0; private set
    var cells = JSONArray(); private set
    var cellKey = ""; private set
    private val sim = JSONObject()
    private val net = JSONObject()

    val gen: String
        get() = when {
            dataType == TelephonyManager.NETWORK_TYPE_NR -> "5G SA"
            override in 3..5 -> "5G NSA"
            dataType == TelephonyManager.NETWORK_TYPE_LTE -> "4G"
            dataType in setOf(3, 5, 6, 8, 9, 10, 12, 14, 15, 17) -> "3G"
            dataType in setOf(1, 2, 4, 7, 11, 16) -> "2G"
            else -> "?"
        }

    val key get() = "$gen|$svc|$call|${sim.optString("sim")}|${sim.optString("smcc")}|${net.optString("nmcc")}"

    fun start() {
        sims()
        try { dataType = tm.dataNetworkType } catch (_: Exception) {}
        try { onCells(tm.allCellInfo) } catch (_: Exception) {}
        if (Build.VERSION.SDK_INT >= 31) {
            reg(object : TelephonyCallback(), TelephonyCallback.SignalStrengthsListener {
                override fun onSignalStrengthsChanged(s: SignalStrength) = onSignal(s)
            })
            reg(object : TelephonyCallback(), TelephonyCallback.CellInfoListener {
                override fun onCellInfoChanged(l: MutableList<CellInfo>) = onCells(l)
            })
            reg(object : TelephonyCallback(), TelephonyCallback.ServiceStateListener {
                override fun onServiceStateChanged(s: ServiceState) = onService(s)
            })
            reg(object : TelephonyCallback(), TelephonyCallback.DisplayInfoListener {
                override fun onDisplayInfoChanged(d: TelephonyDisplayInfo) = onDisplay(d.networkType, d.overrideNetworkType)
            })
            reg(object : TelephonyCallback(), TelephonyCallback.CallStateListener {
                override fun onCallStateChanged(s: Int) = onCall(s)
            })
        } else {
            legacy = object : PhoneStateListener() {
                override fun onSignalStrengthsChanged(s: SignalStrength) = onSignal(s)
                override fun onCellInfoChanged(l: MutableList<CellInfo>?) = onCells(l)
                override fun onServiceStateChanged(s: ServiceState) = onService(s)
                override fun onCallStateChanged(s: Int, n: String?) = onCall(s)
                override fun onDisplayInfoChanged(d: TelephonyDisplayInfo) = onDisplay(d.networkType, d.overrideNetworkType)
            }
            val all = PhoneStateListener.LISTEN_SIGNAL_STRENGTHS or PhoneStateListener.LISTEN_CELL_INFO or
                PhoneStateListener.LISTEN_SERVICE_STATE or PhoneStateListener.LISTEN_CALL_STATE
            try { tm.listen(legacy, all or if (Build.VERSION.SDK_INT >= 30) PhoneStateListener.LISTEN_DISPLAY_INFO_CHANGED else 0) }
            catch (_: Exception) { try { tm.listen(legacy, all) } catch (_: Exception) {} }
        }
    }

    fun stop() {
        cbs.forEach { tm.unregisterTelephonyCallback(it) }
        legacy?.let { tm.listen(it, PhoneStateListener.LISTEN_NONE) }
    }

    private fun reg(cb: TelephonyCallback) {
        try { tm.registerTelephonyCallback(run, cb); cbs += cb } catch (_: Exception) {}
    }

    fun sims() {
        sim.put("sim", when (tm.simState) {
            TelephonyManager.SIM_STATE_ABSENT -> "absent"
            TelephonyManager.SIM_STATE_READY -> "ready"
            TelephonyManager.SIM_STATE_PIN_REQUIRED, TelephonyManager.SIM_STATE_PUK_REQUIRED,
            TelephonyManager.SIM_STATE_NETWORK_LOCKED -> "locked"
            else -> "?"
        })
        sim.put("smcc", tm.simOperator ?: "").put("sco", tm.simCountryIso ?: "")
        if (Build.VERSION.SDK_INT >= 28) sim.put("carr", tm.simCarrierId).put("carrn", tm.simCarrierIdName?.toString() ?: "")
        onChange()
    }

    private fun onSignal(s: SignalStrength) {
        val css = if (Build.VERSION.SDK_INT >= 29) s.cellSignalStrengths.maxByOrNull { it.level } else null
        dbm = css?.dbm ?: 0
        lvl = css?.level ?: s.level
    }

    private fun onService(s: ServiceState) {
        svc = s.state
        net.put("op", (s.operatorAlphaLong ?: "").replace("|", " ")).put("roam", if (s.roaming) 1 else 0)
            .put("nmcc", s.operatorNumeric ?: "").put("nco", try { tm.networkCountryIso } catch (_: Exception) { "" })
        onChange()
    }

    private fun onDisplay(type: Int, ov: Int) {
        dataType = type
        override = ov
        onChange()
    }

    private fun onCall(s: Int) {
        call = s
        onChange()
    }

    private fun onCells(l: List<CellInfo>?) {
        val a = JSONArray()
        l?.forEach { ci -> cell(ci)?.let { a.put(it) } }
        cells = a
        cellKey = (0 until a.length()).joinToString(",") { a.getJSONObject(it).let { o -> "${o.opt("t")}${o.opt("ci")}${o.opt("pci")}" } }
    }

    private fun JSONObject.n(k: String, v: Int) { if (v != Int.MAX_VALUE && v != Int.MIN_VALUE) put(k, v) }
    private fun JSONObject.n(k: String, v: Long) { if (v != Long.MAX_VALUE && v != Int.MAX_VALUE.toLong()) put(k, v) }

    private fun cell(ci: CellInfo): JSONObject? = JSONObject().apply {
        put("r", if (ci.isRegistered) 1 else 0)
        when {
            ci is CellInfoLte -> {
                val i = ci.cellIdentity
                val s = ci.cellSignalStrength
                put("t", "L"); n("ci", i.ci); n("pci", i.pci); n("tac", i.tac); n("ch", i.earfcn)
                if (Build.VERSION.SDK_INT >= 28) n("bw", i.bandwidth)
                if (Build.VERSION.SDK_INT >= 30) i.bands.firstOrNull()?.let { put("bd", it) }
                n("rsrp", s.rsrp); n("rsrq", s.rsrq); n("snr", s.rssnr); n("ta", s.timingAdvance)
                if (Build.VERSION.SDK_INT >= 26) n("cqi", s.cqi)
                if (Build.VERSION.SDK_INT >= 29) n("rssi", s.rssi)
                if (Build.VERSION.SDK_INT >= 28) i.mobileNetworkOperator?.let { put("op", it) }
            }
            Build.VERSION.SDK_INT >= 29 && ci is CellInfoNr -> {
                val i = ci.cellIdentity as CellIdentityNr
                val s = ci.cellSignalStrength as CellSignalStrengthNr
                put("t", "N"); n("ci", i.nci); n("pci", i.pci); n("tac", i.tac); n("ch", i.nrarfcn)
                n("rsrp", s.ssRsrp); n("rsrq", s.ssRsrq); n("sinr", s.ssSinr); n("crsrp", s.csiRsrp)
                put("op", "${i.mccString ?: ""}${i.mncString ?: ""}")
            }
            ci is CellInfoGsm -> {
                val i = ci.cellIdentity
                val s = ci.cellSignalStrength
                put("t", "G"); n("lac", i.lac); n("ci", i.cid); n("ch", i.arfcn); n("bsic", i.bsic)
                n("rssi", s.dbm); n("ta", s.timingAdvance)
                if (Build.VERSION.SDK_INT >= 28) i.mobileNetworkOperator?.let { put("op", it) }
            }
            ci is CellInfoWcdma -> {
                val i = ci.cellIdentity
                val s = ci.cellSignalStrength
                put("t", "W"); n("lac", i.lac); n("ci", i.cid); n("psc", i.psc); n("ch", i.uarfcn); n("rscp", s.dbm)
                if (Build.VERSION.SDK_INT >= 30) n("ecno", s.ecNo)
                if (Build.VERSION.SDK_INT >= 28) i.mobileNetworkOperator?.let { put("op", it) }
            }
            else -> return null
        }
    }

    fun into(s: JSONObject, withCells: Boolean) {
        s.put("dbm", dbm).put("lvl", lvl).put("gen", gen).put("svc", svc).put("call", call)
        sim.keys().forEach { s.put(it, sim.get(it)) }
        net.keys().forEach { s.put(it, net.get(it)) }
        (0 until cells.length()).map { cells.getJSONObject(it) }.firstOrNull { it.optInt("r") == 1 }?.let { s.put("cell", it.opt("ci") ?: "?") }
        if (withCells) s.put("cells", cells)
    }
}
