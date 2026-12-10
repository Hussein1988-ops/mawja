package __PACKAGE__

import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** جسر بين واجهة Flutter وخدمة التحميل بالخلفية (يرسل المهام ويستقبل التقدم) */
object DownloadBridge {

    private val uiChannels = HashMap<FlutterEngine, MethodChannel>()

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, "mawja/dl")
        uiChannels[engine] = ch
        ch.setMethodCallHandler { call, result ->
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
                            val started = if (Build.VERSION.SDK_INT >= 26) {
                                app.startForegroundService(i)
                            } else {
                                app.startService(i)
                            }
                            if (started == null) {
                                result.error(
                                    "no_service",
                                    "خدمة التحميل غير مسجلة في AndroidManifest",
                                    null
                                )
                            } else {
                                result.success(true)
                            }
                        } catch (e: Exception) {
                            result.error("start_failed", e.message, null)
                        }
                    }
                }
                "cancel" -> {
                    val id = (call.arguments as? Number)?.toInt() ?: -1
                    val i = Intent(app, DownloadService::class.java)
                        .setAction(DownloadService.ACTION_CANCEL)
                        .putExtra(DownloadService.EXTRA_ID, id)
                    try {
                        app.startService(i)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun unregister(engine: FlutterEngine) {
        uiChannels.remove(engine)?.setMethodCallHandler(null)
    }

    /** يرسل حدث تقدم/اكتمال إلى كل واجهات Flutter المفتوحة */
    fun dispatch(args: Map<String, Any?>) {
        val entries = ArrayList(uiChannels.entries)
        for (entry in entries) {
            try {
                entry.value.invokeMethod("event", args)
            } catch (e: Exception) {
                uiChannels.remove(entry.key)
            }
        }
    }
}
