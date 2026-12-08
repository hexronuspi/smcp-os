package com.smcp.smcp

import android.os.Handler
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import kotlin.random.Random

class GuardLink(
    private val http: OkHttpClient,
    private val cfg: GuardConfig,
    private val h: Handler,
    private val onCfg: (JSONObject) -> Unit,
) : WebSocketListener() {
    @Volatile private var ws: WebSocket? = null
    @Volatile var up = false
        private set
    private var backoff = 1L
    private var closed = false
    private val retry = Runnable { connect() }

    fun connect() {
        if (closed || ws != null) return
        ws = http.newWebSocket(Request.Builder().url(cfg.url.replaceFirst("http", "ws") + "/guard")
            .header("x-api-key", cfg.apiKey).header("x-telemetry-token", cfg.token).build(), this)
    }

    fun kick() {
        if (ws != null || closed) return
        h.removeCallbacks(retry)
        backoff = 1
        connect()
    }

    fun send(o: JSONObject) = up && ws?.send(o.toString()) == true

    fun close() {
        send(JSONObject().put("t", "bye"))
        closed = true
        up = false
        h.removeCallbacks(retry)
        ws?.close(1000, null)
        ws = null
    }

    override fun onOpen(w: WebSocket, r: Response) {
        h.post { if (ws === w) { up = true; backoff = 1 } }
    }

    override fun onMessage(w: WebSocket, text: String) {
        try {
            val m = JSONObject(text)
            if (m.optString("t") == "cfg") m.optJSONObject("cfg")?.let { h.post { onCfg(it) } }
        } catch (_: Exception) {}
    }

    override fun onClosing(w: WebSocket, code: Int, reason: String) {
        w.close(1000, null)
        drop(w)
    }

    override fun onFailure(w: WebSocket, t: Throwable, r: Response?) {
        drop(w)
    }

    private fun drop(w: WebSocket) {
        h.post {
            if (ws !== w) return@post
            ws = null
            up = false
            if (closed) return@post
            h.postDelayed(retry, backoff * 1000 + Random.nextLong(5000))
            backoff = minOf(backoff * 2, 60)
        }
    }
}
