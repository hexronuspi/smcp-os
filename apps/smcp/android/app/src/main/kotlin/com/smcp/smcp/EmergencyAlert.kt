package com.smcp.smcp

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

object EmergencyAlert {
    const val ACK = "com.smcp.smcp.SOS_ACK"
    const val GONE = "com.smcp.smcp.SOS_GONE"
    private const val FLAGS = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

    fun show(ctx: Context, id: Int, title: String, body: String) {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel("smcp_emergency", "Emergency alerts", NotificationManager.IMPORTANCE_HIGH))
        }
        fun pi(action: String, code: Int) = PendingIntent.getBroadcast(ctx, code,
            Intent(ctx, EmergencyReceiver::class.java).setAction(action)
                .putExtra("id", id).putExtra("title", title).putExtra("body", body), FLAGS)
        val open = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
        val n = NotificationCompat.Builder(ctx, "smcp_emergency")
            .setSmallIcon(ctx.applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setColor(0xFFE5484D.toInt())
            .setColorized(true)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setContentIntent(open?.let { PendingIntent.getActivity(ctx, id, it, FLAGS) })
            .addAction(0, "Acknowledge", pi(ACK, id * 2))
            .setDeleteIntent(pi(GONE, id * 2 + 1))
            .build()
        nm.notify(id, n)
    }
}

class EmergencyReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, i: Intent) {
        val id = i.getIntExtra("id", 0)
        if (i.action == EmergencyAlert.ACK) {
            ctx.getSystemService(NotificationManager::class.java).cancel(id)
        } else {
            EmergencyAlert.show(ctx, id, i.getStringExtra("title") ?: "", i.getStringExtra("body") ?: "")
        }
    }
}
