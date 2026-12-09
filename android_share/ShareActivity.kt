package __PACKAGE__

import android.content.Intent
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * شاشة شفافة تظهر فوق التطبيق الذي ضغطت منه "مشاركة"
 * وتعرض لوحة التحميل السريعة بدون الانتقال لتطبيق موجة.
 */
class ShareActivity : FlutterActivity() {

    private val channelName = "mawja/share"

    // نقطة الدخول في Dart (الدالة shareMain داخل main.dart)
    override fun getDartEntrypointFunctionName(): String = "shareMain"

    // خلفية شفافة ليبقى التطبيق السابق ظاهراً خلف اللوحة
    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DownloadBridge.register(flutterEngine, this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSharedText" -> result.success(sharedText())
                    "toast" -> {
                        val msg = call.arguments as? String ?: ""
                        Toast.makeText(this, msg, Toast.LENGTH_LONG).show()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun sharedText(): String? {
        val i = intent ?: return null
        return i.getStringExtra(Intent.EXTRA_TEXT)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        DownloadBridge.unregister(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
