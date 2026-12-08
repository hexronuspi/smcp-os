package com.smcp.smcp

import android.content.Context
import android.util.Base64
import org.json.JSONObject
import java.io.File

class GuardConfig(val url: String, val apiKey: String, val adminPub: ByteArray, val token: String) {
    companion object {
        private fun sp(c: Context) = c.getSharedPreferences("smcp_guard", Context.MODE_PRIVATE)
        private fun b64(s: String) = Base64.decode(s, Base64.NO_WRAP)
        private fun legacy(c: Context) = File(c.filesDir, "bg.json") to File(c.filesDir, "bg.secret")

        fun save(c: Context, url: String, apiKey: String, adminPub: String, token: String) {
            sp(c).edit().putString("url", url).putString("key", apiKey).putString("pub", adminPub)
                .putString("tok", Base64.encodeToString(Keys.seal(token.toByteArray()), Base64.NO_WRAP)).commit()
        }

        fun enabled(c: Context) = sp(c).contains("tok") || legacy(c).first.exists()

        fun clear(c: Context) {
            sp(c).edit().clear().commit()
            legacy(c).toList().forEach { it.delete() }
        }

        fun load(c: Context): GuardConfig? = try {
            val p = sp(c)
            p.getString("tok", null)?.let {
                GuardConfig(p.getString("url", "")!!, p.getString("key", "")!!, b64(p.getString("pub", "")!!),
                    String(Keys.open(b64(it))))
            } ?: migrate(c)
        } catch (_: Exception) {
            null
        }

        private fun migrate(c: Context): GuardConfig? {
            val (json, secret) = legacy(c)
            if (!json.exists() || !secret.exists()) return null
            val m = JSONObject(json.readText())
            val tok = Sodium.open(b64(m.getString("tc")), b64(m.getString("tn")), secret.readBytes()) ?: return null
            save(c, m.getString("url"), m.getString("api_key"), m.getString("admin_pub"), String(tok))
            json.delete()
            secret.delete()
            return load(c)
        }
    }
}
