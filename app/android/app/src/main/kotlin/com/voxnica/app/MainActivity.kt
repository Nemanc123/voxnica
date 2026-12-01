package com.voxnica.app

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.util.Log
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.GetUserMediaImpl
import com.cloudwebrtc.webrtc.MethodCallHandlerImpl
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Пишем нативные падения до того, как Flutter-лог успеет
        // инициализироваться. Файл доступен в app-specific external dir.
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            try {
                val dir = getExternalFilesDir("logs")
                if (dir != null) {
                    dir.mkdirs()
                    File(dir, "native.log").appendText(
                        "${java.util.Date()} [FATAL] ${throwable.stackTraceToString()}\n"
                    )
                }
            } catch (_: Throwable) {
                // Не мешаем штатному обработчику падения.
            }
            previous?.uncaughtException(thread, throwable)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        val hasExtra =
            data?.hasExtra("android.media.projection.extra.EXTRA_MEDIA_PROJECTION") == true
        appendLog(
            "screen share result code=$resultCode request=$requestCode extra=$hasExtra"
        )
        if (resultCode == RESULT_OK && data != null && (requestCode == 1 || hasExtra)) {
            // Сначала поднимаем FGS с типом mediaProjection, затем отдаём
            // результат плагину: он вызовет getMediaProjection(), которому
            // нужен уже работающий foreground service.
            val promoted = ScreenShareService.promote(this)
            appendLog("screen share promoted=$promoted")
        }
        super.onActivityResult(requestCode, resultCode, data)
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

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Показ экрана требует foreground service с типом mediaProjection.
        // Flutter-клиент включает и выключает его вокруг setScreenShareEnabled.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SCREEN_SHARE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        try {
                            ScreenShareService.start(this)
                            result.success(null)
                        } catch (t: Throwable) {
                            Log.e(TAG, "screen share start failed", t)
                            result.error("screen_share", t.message, null)
                        }
                    }
                    "stop" -> {
                        try {
                            ScreenShareService.stop(this)
                            result.success(null)
                        } catch (t: Throwable) {
                            Log.e(TAG, "screen share stop failed", t)
                            result.error("screen_share", t.message, null)
                        }
                    }
                    "requestPermission" -> requestProjectionPermission(result)
                    else -> result.notImplemented()
                }
            }

        // Android-звонок идёт через STREAM_VOICE_CALL, а не STREAM_MUSIC.
        // Отдаём оба стрима и ringer mode, чтобы Dart мог заглушить
        // удалённый звук при системном mute.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "state" -> result.success(audioState())
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Достаёт GetUserMediaImpl из flutter_webrtc и заранее запрашивает
     * MediaProjection. Плагин сохраняет projection data, поэтому следующий
     * setScreenShareEnabled не показывает второе разрешение, а сразу
     * использует уже выданное. FGS с mediaProjection поднимается здесь же,
     * до getMediaProjection().
     */
    private fun requestProjectionPermission(dartResult: MethodChannel.Result) {
        try {
            val plugin = FlutterWebRTCPlugin.sharedSingleton
                ?: throw IllegalStateException("flutter_webrtc plugin is not initialized")
            val handlerField =
                FlutterWebRTCPlugin::class.java.getDeclaredField("methodCallHandler")
            handlerField.isAccessible = true
            val handler = handlerField.get(plugin) as MethodCallHandlerImpl
            val gumField =
                MethodCallHandlerImpl::class.java.getDeclaredField("getUserMediaImpl")
            gumField.isAccessible = true
            val gum = gumField.get(handler) as GetUserMediaImpl

            gum.requestCapturePermission(
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        val granted = result == true
                        if (granted) {
                            val promoted = ScreenShareService.promote(this@MainActivity)
                            appendLog("screen share pre-grant promoted=$promoted")
                            dartResult.success(promoted)
                        } else {
                            appendLog("screen share pre-grant denied")
                            dartResult.success(false)
                        }
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        appendLog("screen share pre-grant error=$code $message")
                        dartResult.error(code, message, details)
                    }

                    override fun notImplemented() {
                        dartResult.notImplemented()
                    }
                },
            )
        } catch (t: Throwable) {
            Log.e(TAG, "screen share pre-grant failed", t)
            appendLog("screen share pre-grant failed: ${t.message}")
            dartResult.error("screen_share", t.message, null)
        }
    }

    private fun audioState(): Map<String, Any> {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val voiceVolume = am.getStreamVolume(AudioManager.STREAM_VOICE_CALL)
        val musicVolume = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        val voiceMax = am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL)
        val musicMax = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)

        val voiceMuted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            am.isStreamMute(AudioManager.STREAM_VOICE_CALL)
        } else {
            voiceVolume == 0
        }
        val musicMuted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            am.isStreamMute(AudioManager.STREAM_MUSIC)
        } else {
            musicVolume == 0
        }

        return mapOf(
            "voiceVolume" to voiceVolume,
            "voiceMax" to voiceMax,
            "voiceMuted" to voiceMuted,
            "musicVolume" to musicVolume,
            "musicMax" to musicMax,
            "musicMuted" to musicMuted,
            "ringer" to am.ringerMode,
        )
    }

    companion object {
        private const val TAG = "Voxnica"
        private const val SCREEN_SHARE_CHANNEL = "voxnica/screen_share"
        private const val AUDIO_CHANNEL = "voxnica/audio"
    }
}
