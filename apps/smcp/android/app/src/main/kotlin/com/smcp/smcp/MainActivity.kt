package com.smcp.smcp

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import android.util.Base64
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "smcp/keystore"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(
                NotificationChannel("smcp_safety", "Safety collection", NotificationManager.IMPORTANCE_LOW))
            nm.createNotificationChannel(
                NotificationChannel("smcp_capture", "Capture", NotificationManager.IMPORTANCE_LOW))
            nm.createNotificationChannel(
                NotificationChannel("smcp_messages", "Messages", NotificationManager.IMPORTANCE_HIGH))
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "deviceSecret" -> result.success(Base64.encodeToString(Keys.deviceSecret(this), Base64.NO_WRAP))
                "bgStart" -> {
                    GuardConfig.save(this, call.argument<String>("url")!!, call.argument<String>("api_key")!!,
                        call.argument<String>("admin_pub")!!, call.argument<String>("token")!!)
                    GuardReceiver.schedule(this)
                    GuardService.start(this)
                    result.success(true)
                }
                "bgStop" -> {
                    stopService(Intent(this, GuardService::class.java))
                    GuardReceiver.cancel(this)
                    GuardConfig.clear(this)
                    result.success(null)
                }
                "bgEnabled" -> result.success(GuardConfig.enabled(this))
                "bgEnsure" -> {
                    if (GuardConfig.enabled(this)) GuardReceiver.schedule(this)
                    GuardService.start(this)
                    result.success(null)
                }
                "oem" -> result.success(Oem.items())
                "oemOpen" -> result.success(Oem.open(this, call.arguments as String))
                "secure" -> {
                    if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
                "sos" -> {
                    EmergencyAlert.show(applicationContext, call.argument<Int>("id") ?: 0,
                        call.argument<String>("title") ?: "", call.argument<String>("body") ?: "")
                    result.success(null)
                }
                "batteryUnrestricted" -> result.success(isIgnoringBattery())
                "requestBattery" -> {
                    if (!isIgnoringBattery()) {
                        try {
                            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                        } catch (_: Exception) {}
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun isIgnoringBattery(): Boolean {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(packageName)
    }
}
