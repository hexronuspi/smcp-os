package com.smcp.smcp

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

object Oem {
    private val xiaomi get() = Build.MANUFACTURER.lowercase() in setOf("xiaomi", "redmi", "poco")

    fun items(): List<String> = if (xiaomi) listOf("autostart", "battery", "background", "recents") else emptyList()

    fun open(a: Activity, key: String): Boolean {
        val pkg = a.packageName
        val list = when (key) {
            "autostart" -> listOf(Intent().setClassName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"))
            "battery" -> listOf(Intent().setClassName("com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity")
                .putExtra("package_name", pkg).putExtra("package_label", "SMCP"))
            "background" -> listOf(Intent("miui.intent.action.APP_PERM_EDITOR")
                .setClassName("com.miui.securitycenter", "com.miui.permcenter.permissions.PermissionsEditorActivity").putExtra("extra_pkgname", pkg))
            else -> emptyList()
        } + Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$pkg"))
        return list.any { runCatching { a.startActivity(it) }.isSuccess }
    }
}
