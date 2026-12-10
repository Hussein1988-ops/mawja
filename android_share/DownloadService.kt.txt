package __PACKAGE__

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.nio.ByteBuffer

/**
 * خدمة تحميل بالخلفية (Foreground Service):
 * تستمر حتى لو أُغلقت لوحة المشاركة أو التطبيق، وتعرض إشعار تقدم مع زر إلغاء.
 * التحميل نفسه ينفّذه كود Dart (الدالة downloadMain) داخل محرك Flutter خاص بالخدمة.
 */
class DownloadService : Service() {

    companion object {
        const val ACTION_ENQUEUE = "mawja.action.ENQUEUE"
        const val ACTION_CANCEL = "mawja.action.CANCEL"
        const val EXTRA_JOB = "job"
        const val EXTRA_ID = "id"
        private const val CH_PROGRESS = "mawja_progress"
        private const val CH_DONE = "mawja_done"
        private const val FG_ID = 7001
        private const val JOB_BASE = 8000
        private const val DONE_BASE = 9000000
    }

    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var dartReady = false
    private val pending = ArrayList<String>()
    private val titles = HashMap<Int, String>()
    private var wakeLock: PowerManager.WakeLock? = null

    private val nm: NotificationManager
        get() = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannels()
        startForeground(FG_ID, summaryNotification())
        acquireWakeLock()
        startEngine()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_ENQUEUE -> {
                val job = intent.getStringExtra(EXTRA_JOB)
                if (job != null) {
                    try {
                        val o = JSONObject(job)
                        val id = o.getInt("id")
                        titles[id] = o.optString("title", o.optString("name", "ملف"))
                        notifyProgress(id, -1, "جاري التحضير...")
                    } catch (e: Exception) {
                        // تجاهل: سيُرسل Dart النتيجة لاحقاً
                    }
                    if (dartReady) {
                        channel?.invokeMethod("enqueue", job)
                    } else {
                        pending.add(job)
                    }
                    updateSummary()
                }
            }
            ACTION_CANCEL -> {
                val id = intent.getIntExtra(EXTRA_ID, -1)
                if (titles.isEmpty()) {
                    stopSelfSafely()
                } else if (id >= 0) {
                    channel?.invokeMethod("cancel", id)
                }
            }
        }
        return START_NOT_STICKY
    }

    // ---------------------- محرك Flutter الخاص بالخدمة ----------------------
    private fun startEngine() {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)

        // بدون تسجيل الإضافات (التحميل يستخدم Dart فقط)
        val e = FlutterEngine(applicationContext, null, false)
        engine = e

        val ch = MethodChannel(e.dartExecutor.binaryMessenger, "mawja/dl_service")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    dartReady = true
                    flushPending()
                    result.success(null)
                }
                "progress" -> {
                    val id = call.argument<Int>("id") ?: 0
                    val pct = call.argument<Int>("pct") ?: -1
                    val text = call.argument<String>("text") ?: ""
                    notifyProgress(id, pct, text)
                    result.success(null)
                }
                "mux" -> {
                    val v = call.argument<String>("video") ?: ""
                    val a = call.argument<String>("audio") ?: ""
                    val o = call.argument<String>("out") ?: ""
                    Thread {
                        val ok = muxFiles(v, a, o)
                        Handler(Looper.getMainLooper()).post { result.success(ok) }
                    }.start()
                }
                "finish" -> {
                    val id = call.argument<Int>("id") ?: 0
                    val state = call.argument<String>("state") ?: "failed"
                    val name = call.argument<String>("name") ?: ""
                    val reason = call.argument<String>("reason") ?: ""
                    finishJob(id, state, name, reason)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val entry = DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "downloadMain")
        e.dartExecutor.executeDartEntrypoint(entry)
    }

    private fun flushPending() {
        val list = ArrayList(pending)
        pending.clear()
        for (j in list) {
            channel?.invokeMethod("enqueue", j)
        }
    }

    // ---------------------- الإشعارات ----------------------
    private fun createChannels() {
        if (Build.VERSION.SDK_INT < 26) return
        nm.createNotificationChannel(
            NotificationChannel(CH_PROGRESS, "تقدم التحميل", NotificationManager.IMPORTANCE_LOW)
        )
        nm.createNotificationChannel(
            NotificationChannel(CH_DONE, "اكتمال التحميل", NotificationManager.IMPORTANCE_DEFAULT)
        )
    }

    private fun newBuilder(channelId: String): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, channelId)
        else Notification.Builder(this)

    private fun immutableFlag(base: Int): Int =
        if (Build.VERSION.SDK_INT >= 23) base or PendingIntent.FLAG_IMMUTABLE else base

    private fun openAppIntent(): PendingIntent {
        val launch = packageManager.getLaunchIntentForPackage(packageName) ?: Intent()
        return PendingIntent.getActivity(
            this, 0, launch, immutableFlag(PendingIntent.FLAG_UPDATE_CURRENT)
        )
    }

    private fun cancelIntent(id: Int): PendingIntent {
        val i = Intent(this, DownloadService::class.java)
            .setAction(ACTION_CANCEL)
            .putExtra(EXTRA_ID, id)
        return PendingIntent.getService(
            this, id, i, immutableFlag(PendingIntent.FLAG_UPDATE_CURRENT)
        )
    }

    private fun summaryNotification(): Notification {
        val n = titles.size
        val text = if (n <= 0) "جاري التحضير..." else "جاري تحميل $n ملف"
        return newBuilder(CH_PROGRESS)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("موجة")
            .setContentText(text)
            .setOngoing(true)
            .setContentIntent(openAppIntent())
            .build()
    }

    private fun updateSummary() {
        nm.notify(FG_ID, summaryNotification())
    }

    private fun notifyProgress(id: Int, pct: Int, text: String) {
        val title = titles[id] ?: "تحميل"
        val b = newBuilder(CH_PROGRESS)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(100, if (pct < 0) 0 else pct, pct < 0)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "إلغاء",
                cancelIntent(id)
            )
        nm.notify(JOB_BASE + id, b.build())
        DownloadBridge.dispatch(
            hashMapOf("id" to id, "state" to "progress", "pct" to pct, "text" to text)
        )
    }

    private fun finishJob(id: Int, state: String, name: String, reason: String) {
        nm.cancel(JOB_BASE + id)
        DownloadBridge.dispatch(
            hashMapOf("id" to id, "state" to state, "reason" to reason, "name" to name)
        )
        val title = titles.remove(id) ?: name
        if (state == "done") {
            val n = newBuilder(CH_DONE)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle("تم التحميل")
                .setContentText(name)
                .setAutoCancel(true)
                .setContentIntent(openAppIntent())
                .build()
            nm.notify(DONE_BASE + id, n)
        } else if (state == "failed") {
            val n = newBuilder(CH_DONE)
                .setSmallIcon(android.R.drawable.stat_notify_error)
                .setContentTitle("فشل التحميل")
                .setContentText("$title — $reason")
                .setAutoCancel(true)
                .setContentIntent(openAppIntent())
                .build()
            nm.notify(DONE_BASE + id, n)
        }
        if (titles.isEmpty()) {
            stopSelfSafely()
        } else {
            updateSummary()
        }
    }

    // ---------------------- دمج فيديو + صوت بدون إعادة ترميز ----------------------
    private fun selectTrack(ex: MediaExtractor, prefix: String): Int {
        for (i in 0 until ex.trackCount) {
            val mime = ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: ""
            if (mime.startsWith(prefix)) return i
        }
        return -1
    }

    private fun muxFiles(videoPath: String, audioPath: String, outPath: String): Boolean {
        val vEx = MediaExtractor()
        val aEx = MediaExtractor()
        var muxer: MediaMuxer? = null
        try {
            vEx.setDataSource(videoPath)
            aEx.setDataSource(audioPath)
            val vTrack = selectTrack(vEx, "video/")
            val aTrack = selectTrack(aEx, "audio/")
            if (vTrack < 0 || aTrack < 0) return false
            vEx.selectTrack(vTrack)
            aEx.selectTrack(aTrack)

            val m = MediaMuxer(outPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = m
            val vOut = m.addTrack(vEx.getTrackFormat(vTrack))
            val aOut = m.addTrack(aEx.getTrackFormat(aTrack))
            m.start()

            val buf = ByteBuffer.allocate(8 * 1024 * 1024)
            val info = MediaCodec.BufferInfo()
            var vDone = false
            var aDone = false
            while (true) {
                val vt = if (vDone) -1L else vEx.sampleTime
                val at = if (aDone) -1L else aEx.sampleTime
                if (vt < 0) vDone = true
                if (at < 0) aDone = true
                if (vDone && aDone) break

                val useVideo = !vDone && (aDone || vt <= at)
                val ex = if (useVideo) vEx else aEx
                val track = if (useVideo) vOut else aOut

                buf.clear()
                val size = ex.readSampleData(buf, 0)
                if (size < 0) {
                    if (useVideo) vDone = true else aDone = true
                    continue
                }
                info.offset = 0
                info.size = size
                info.presentationTimeUs = ex.sampleTime
                info.flags =
                    if ((ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0)
                        MediaCodec.BUFFER_FLAG_KEY_FRAME
                    else 0
                m.writeSampleData(track, buf, info)
                ex.advance()
            }
            m.stop()
            return true
        } catch (e: Exception) {
            return false
        } finally {
            try { vEx.release() } catch (e: Exception) {}
            try { aEx.release() } catch (e: Exception) {}
            try { muxer?.release() } catch (e: Exception) {}
        }
    }

    private fun stopSelfSafely() {
        stopForeground(true)
        stopSelf()
    }

    private fun acquireWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "mawja:download").apply {
                acquire(6 * 60 * 60 * 1000L)
            }
        } catch (e: Exception) {
            // تجاهل
        }
    }

    override fun onDestroy() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
            // تجاهل
        }
        channel?.setMethodCallHandler(null)
        engine?.destroy()
        engine = null
        super.onDestroy()
    }
}
