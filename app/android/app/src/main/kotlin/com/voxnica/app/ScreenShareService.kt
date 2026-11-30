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
import java.io.File

/**
 * Держит приложение в foreground, пока идёт захват экрана.
 *
 * Android 14+ не разрешает startForeground с типом mediaProjection до
 * выдачи разрешения. Поэтому сервис сразу становится foreground с типом
 * dataSync (короткая фаза разрешения), а после grant переключается на
 * mediaProjection через [promote] из MainActivity.onActivityResult.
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
        return try {
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            appendLog("screen share service dataSync foreground")
            START_NOT_STICKY
        } catch (t: Throwable) {
            Log.e(TAG, "screen share dataSync foreground failed", t)
            appendLog("screen share dataSync failed: ${t.message}")
            stopSelf()
            START_NOT_STICKY
        }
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
        appendLog("screen share mediaProjection foreground ok")
        true
    } catch (t: Throwable) {
        Log.e(TAG, "screen share mediaProjection foreground failed", t)
        appendLog("screen share mediaProjection failed: ${t.message}")
        false
    }

    private fun appendLog(message: String) {
        try {
            val dir = getExternalFilesDir("logs") ?: return
            dir.mkdirs()
            File(dir, "voxnica.log").appendText(
                "${java.util.Date()} [INFO] $message\n"
            )
        } catch (_: Throwable) {
            // Лог не должен мешать работе.
        }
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
            val intent = Intent(context, ScreenShareService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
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
