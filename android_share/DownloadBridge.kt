package __PACKAGE__

import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** جسر بين واجهة Flutter وخدمة التحميل بالخلفية */
object DownloadBridge {
    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, "mawja/dl")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enqueue" -> {
                        val json = call.arguments as? String
                        if (json == null) {
                            result.error("bad_args", "job json missing", null)
                        } else {
                            val i = Intent(app, DownloadService::class.java)
                                .setAction(DownloadService.ACTION_ENQUEUE)
                                .putExtra(DownloadService.EXTRA_JOB, json)
                            try {
                                if (Build.VERSION.SDK_INT >= 26) {
                                    app.startForegroundService(i)
                                } else {
                                    app.startService(i)
                                }
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("start_failed", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
