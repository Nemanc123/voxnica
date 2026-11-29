package com.voxnica.app

import android.os.Bundle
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

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Показ экрана требует foreground service с типом mediaProjection.
        // Flutter-клиент включает и выключает его вокруг setScreenShareEnabled.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SCREEN_SHARE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        ScreenShareService.start(this)
                        result.success(null)
                    }
                    "stop" -> {
                        ScreenShareService.stop(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    companion object {
        private const val SCREEN_SHARE_CHANNEL = "voxnica/screen_share"
    }
}
