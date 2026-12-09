package __PACKAGE__

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** الشاشة الرئيسية: تضيف جسر التحميل بالخلفية فقط */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DownloadBridge.register(flutterEngine, this)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        DownloadBridge.unregister(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
