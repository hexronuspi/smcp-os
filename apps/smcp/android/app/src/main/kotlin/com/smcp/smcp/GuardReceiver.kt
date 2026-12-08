package com.smcp.smcp

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import com.google.android.gms.location.ActivityTransitionResult

class GuardReceiver : BroadcastReceiver() {
    companion object {
        const val AR = "com.smcp.smcp.AR"
        private const val WD = "com.smcp.smcp.WATCHDOG"

        fun pi(c: Context, action: String, mutable: Boolean = false): PendingIntent = PendingIntent.getBroadcast(c, action.hashCode(),
            Intent(c, GuardReceiver::class.java).setAction(action),
            PendingIntent.FLAG_UPDATE_CURRENT or if (mutable && Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_IMMUTABLE)

        fun schedule(c: Context) = c.getSystemService(AlarmManager::class.java).setInexactRepeating(AlarmManager.ELAPSED_REALTIME_WAKEUP,
            SystemClock.elapsedRealtime() + AlarmManager.INTERVAL_FIFTEEN_MINUTES, AlarmManager.INTERVAL_FIFTEEN_MINUTES, pi(c, WD))

        fun cancel(c: Context) = c.getSystemService(AlarmManager::class.java).cancel(pi(c, WD))
    }

    override fun onReceive(c: Context, i: Intent) {
        if (i.action == AR) ActivityTransitionResult.extractResult(i)?.transitionEvents?.lastOrNull()?.let {
            GuardService.instance?.onActivity(it.activityType)
        } else GuardService.start(c)
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        GuardReceiver.schedule(c)
        GuardService.start(c)
    }
}
