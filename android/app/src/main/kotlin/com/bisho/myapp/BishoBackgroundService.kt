package com.bisho.myapp

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps Bisho IDE's process alive while the user has explicitly moved the app
 * to the background or while a long local build/engine operation is running.
 * The service is reference-counted by MainActivity and is stopped when all
 * background work has completed and the user returns to the app.
 */
class BishoBackgroundService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var cpuAwakeTaskCount = 0

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NOTIFICATION_ID, createNotification())
        when (intent?.action) {
            ACTION_KEEP_CPU_AWAKE -> {
                cpuAwakeTaskCount++
                acquireCpuWakeLock()
            }
            ACTION_ALLOW_CPU_SLEEP -> {
                cpuAwakeTaskCount = (cpuAwakeTaskCount - 1).coerceAtLeast(0)
                if (cpuAwakeTaskCount == 0) releaseCpuWakeLock()
            }
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        releaseCpuWakeLock()
        super.onDestroy()
    }

    private fun acquireCpuWakeLock() {
        if (wakeLock?.isHeld == true) return
        val powerManager = getSystemService(POWER_SERVICE) as PowerManager
        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "$packageName:BishoBackgroundWork"
        ).apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseCpuWakeLock() {
        wakeLock?.let { lock ->
            if (lock.isHeld) lock.release()
        }
        wakeLock = null
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "مهام Bisho IDE في الخلفية",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "إشعار أثناء استمرار البناء المحلي وتجهيز محرك Linux في الخلفية."
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    private fun createNotification(): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("Bisho IDE يعمل في الخلفية")
            .setContentText("تستمر مهام البناء وتجهيز المحرك أثناء استخدام تطبيق آخر.")
            .setContentIntent(contentIntent)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
    }

    companion object {
        const val ACTION_KEEP_CPU_AWAKE = "com.bisho.myapp.action.KEEP_CPU_AWAKE"
        const val ACTION_ALLOW_CPU_SLEEP = "com.bisho.myapp.action.ALLOW_CPU_SLEEP"
        private const val CHANNEL_ID = "bisho_background_work"
        private const val NOTIFICATION_ID = 2801
    }
}
