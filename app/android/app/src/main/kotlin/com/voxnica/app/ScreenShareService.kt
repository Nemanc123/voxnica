package com.voxnica.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * Держит приложение в foreground, пока идёт захват экрана.
 *
 * Важно: foreground с типом mediaProjection поднимается только после того,
 * как пользователь выдал разрешение MediaProjection. На Android 14+
 * startForeground() до разрешения бросает SecurityException и роняет
 * сервис/процесс. Поэтому сервис стартует заранее как обычный, а
 * [promote] вызывается из MainActivity.onActivityResult.
 */
class ScreenShareService : Service() {
    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Намеренно не вызываем startForeground(): разрешения ещё нет.
        return START_NOT_STICKY
    }

    private fun promoteToForeground(): Boolean = try {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        true
    } catch (t: Throwable) {
        Log.e(TAG, "screen share foreground failed", t)
        false
    }

    private fun buildNotification(): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID,
                        "Демонстрация экрана",
                        NotificationManager.IMPORTANCE_LOW,
                    ),
                )
            }
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        return builder
            .setContentTitle("Демонстрация экрана")
            .setContentText("Экран транслируется в голосовой канал")
            .setSmallIcon(android.R.drawable.ic_menu_share)
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val TAG = "Voxnica"
        private const val CHANNEL_ID = "screen_share"
        private const val NOTIFICATION_ID = 4211

        private var instance: ScreenShareService? = null

        fun start(context: Context) {
            // Обычный startService: foreground поднимем после разрешения.
            context.startService(Intent(context, ScreenShareService::class.java))
        }

        fun promote(context: Context): Boolean {
            val service = instance
            if (service == null) {
                Log.e(TAG, "screen share service is not running")
                return false
            }
            return service.promoteToForeground()
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ScreenShareService::class.java))
        }
    }
}
