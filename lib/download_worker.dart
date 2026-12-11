import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'audio_support.dart';
import 'extractor_engine.dart';
import 'hu92_dl.dart';
import 'mp3_converter.dart';

/// يعمل داخل خدمة الأندرويد (DownloadService) حتى لو أُغلقت اللوحة أو التطبيق.
/// يستقبل المهام من الكود الأصلي ويرسل التقدم للإشعارات.
///
/// التغيير الجوهري: الواجهة تستخرج رابط الستريم مرة واحدة، والخدمة تحمّله
/// مباشرة بمكتبة Hu92 DL بدل إعادة تحليل صفحة يوتيوب داخل محرك الخلفية
/// (وهو ما كان يعلّق التحميل على "جاري التحضير..." ثم يفشل).
/// إن فشل الرابط المباشر نرجع تلقائياً لمكتبة يوتيوب كخطة بديلة.
class DownloadWorker {
  static const MethodChannel _ch = MethodChannel('mawja/dl_service');
  static final Set<int> _cancelled = {};

  static Future<void> start() async {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'enqueue') {
        final job = jsonDecode(call.arguments as String) as Map<String, dynamic>;
        _run(job); // بدون await: عدة تحميلات بنفس الوقت
      } else if (call.method == 'cancel') {
        final id = call.arguments as int;
        _cancelled.add(id);
      }
      return null;
    });
    await _ch.invokeMethod('ready');
  }

  static String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

  /// سبب الفشل بصيغة يفهمها المستخدم (مع نوع الخطأ للأخطاء غير المتوقعة)
  static String _reason(Object e) {
    if (e is Hu92Exception) return e.message;
    if (e is DioException) {
      final code = e.response?.statusCode;
      if (code != null) return 'خطأ $code';
      if (e.type == DioExceptionType.connectionError) return 'تعذر الاتصال';
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        return 'انتهت مهلة الاتصال';
      }
      return 'خطأ شبكة';
    }
    final t = '${e.runtimeType}: $e';
    return t.length > 80 ? t.substring(0, 80) : t;
  }

  static Future<void> _deleteQuiet(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// يحمّل ستريماً واحداً: الرابط المباشر أولاً ثم مكتبة يوتيوب كبديل
  static Future<void> _fetch({
    required String? url,
    required int size,
    required int? tag,
    required String? videoUrl,
    required String dest,
    required String logDir,
    required void Function(int received, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    final canFallback = tag != null && videoUrl != null && videoUrl.isNotEmpty;

    if (url != null && url.isNotEmpty) {
      try {
        await Hu92Downloader.download(
          url: url,
          savePath: dest,
          knownSize: size,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        return;
      } on Hu92Cancelled {
        throw const DownloadCancelled();
      } catch (e, st) {
        await Hu92Log.write(logDir, 'Hu92 direct download failed', e, st);
        if (!canFallback) {
          // ملف عادي: محاولة أخيرة بـ Dio البسيط
          await _deleteQuiet(dest);
          await _plainDio(url, dest, onProgress, isCancelled, logDir, e);
          return;
        }
      }
    }

    if (canFallback) {
      await _deleteQuiet(dest);
      try {
        await ExtractorEngine.downloadYoutubeByTag(
          videoUrl,
          tag,
          dest,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
      } catch (e, st) {
        if (e is! DownloadCancelled) {
          await Hu92Log.write(logDir, 'YouTube library fallback failed', e, st);
        }
        rethrow;
      }
      return;
    }
    throw const Hu92Exception('لا يوجد رابط صالح للتحميل');
  }

  static Future<void> _plainDio(
    String url,
    String dest,
    void Function(int, int) onProgress,
    bool Function() isCancelled,
    String logDir,
    Object firstError,
  ) async {
    final token = CancelToken();
    final timer = Stream.periodic(const Duration(milliseconds: 400)).listen((_) {
      if (isCancelled() && !token.isCancelled) token.cancel('user');
    });
    try {
      await Dio().download(
        url,
        dest,
        cancelToken: token,
        options: Options(headers: Hu92Headers.forUrl(url)),
        onReceiveProgress: onProgress,
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) throw const DownloadCancelled();
      // نُظهر السبب الأول لأنه الأقرب للمشكلة الحقيقية
      throw firstError;
    } finally {
      await timer.cancel();
    }
  }

  static Future<void> _run(Map<String, dynamic> job) async {
    final int id = job['id'] as int;
    final String path = job['path'] as String;
    final String name = (job['name'] ?? '') as String;
    final String type = (job['type'] ?? '') as String;
    final String kind = (job['kind'] ?? 'http') as String;
    final bool toMp3 = job['toMp3'] == true;
    final bool extractAudio = job['extractAudio'] == true ||
        job['audioOnly'] == true ||
        toMp3 ||
        job['audioFormat'] != null;
    final MawjaAudioFormat audioFormat = MawjaAudioFormat.fromName(
      (job['audioFormat'] ?? (toMp3 ? 'mp3' : 'm4a'))?.toString(),
    );
    final int mp3Bitrate = (job['mp3Bitrate'] as num?)?.toInt() ??
        audioFormat.defaultBitrateKbps;
    final String? url = job['url'] as String?;
    final String? audioUrl = job['audioUrl'] as String?;
    final String? videoUrl = job['videoUrl'] as String?;
    final int size = (job['size'] as num?)?.toInt() ?? 0;
    final int audioSize = (job['audioSize'] as num?)?.toInt() ?? 0;
    final int? tag = (job['tag'] as num?)?.toInt();
    final int? audioTag = (job['audioTag'] as num?)?.toInt();
    final String logDir = File(path).parent.path;

    // ملفات مؤقتة خاصة بهذه المهمة (رقم المهمة يمنع تعارض مهمتين بنفس الاسم)
    final String partPath = '$path.$id.part';
    final String vPath = '$path.$id.v.part';
    final String aPath = '$path.$id.a.part';
    final String srcPath = '$path.$id.src.m4a';
    final String mp3Part = '$path.$id.${audioFormat.ext}.part';

    final sw = Stopwatch()..start();
    bool isCancelled() => _cancelled.contains(id);

    void send(int pct, String text, {bool force = false}) {
      if (!force && sw.elapsedMilliseconds < 700) return;
      sw.reset();
      sw.start();
      _ch.invokeMethod('progress', {'id': id, 'pct': pct, 'text': text});
    }

    // تقدم عادي (من 0 إلى 100)
    void progress(int received, int total) {
      final finished = total > 0 && received >= total;
      final pct = total > 0 ? (received * 100 ~/ total) : -1;
      final text =
          total > 0 ? '${_mb(received)} / ${_mb(total)}' : _mb(received);
      send(pct, text, force: finished);
    }

    // تقدم مرحلة ضمن نطاق (base .. base+span)
    void stage(int base, int span, String label, int r, int t) {
      final finished = t > 0 && r >= t;
      final pct = t > 0 ? base + (r * span ~/ t) : -1;
      send(pct, '$label ${_mb(r)} / ${_mb(t)}', force: finished);
    }

    try {
      await _ch.invokeMethod(
          'progress', {'id': id, 'pct': -1, 'text': 'جاري التحضير...'});

      if ((kind == 'yt' || kind == 'yt_audio' || type == 'audio') &&
          extractAudio) {
        // تحميل المسار الصوتي للفيديو/المقطع → تحويل متعدد الصيغ (FFmpeg/LAME)
        if (!MawjaAudioEngine.isSupported) {
          throw const Hu92Exception(
            'محرك الصوتيات غير مفعّل في هذه النسخة من التطبيق',
          );
        }
        final probe = await MawjaAudioEngine.probeEngine();
        await Hu92Log.write(
          logDir,
          'Audio probe (${audioFormat.ext}, ${mp3Bitrate}kbps)',
          jsonEncode(probe),
          StackTrace.current,
        );

        await _fetch(
          url: audioUrl ?? url,
          size: audioSize > 0 ? audioSize : size,
          tag: audioTag ?? tag,
          videoUrl: videoUrl,
          dest: srcPath,
          logDir: logDir,
          onProgress: (r, t) => stage(0, 80, 'تحميل الصوت', r, t),
          isCancelled: isCancelled,
        );
        if (isCancelled()) throw const DownloadCancelled();

        if (!await MawjaAudioEngine.isValidAudioFile(srcPath)) {
          throw const Hu92Exception('فشل تحميل ملف الصوت المصدر قبل التحويل');
        }

        final label = 'جاري التحويل إلى ${audioFormat.ext.toUpperCase()}...';
        send(80, label, force: true);
        bool ok = false;
        try {
          ok = await MawjaAudioEngine.convertToFormat(
            inputPath: srcPath,
            outputPath: mp3Part,
            format: audioFormat,
            bitrateKbps: mp3Bitrate,
            onProgress: (p) {
              final pct = 80 + (p * 19).round();
              send(pct.clamp(80, 99).toInt(), label);
            },
            isCancelled: isCancelled,
          );
        } catch (e, st) {
          await Hu92Log.write(logDir, 'Audio conversion crashed', e, st);
          throw Hu92Exception('فشل التحويل إلى ${audioFormat.ext.toUpperCase()}: $e');
        }
        if (isCancelled()) throw const DownloadCancelled();
        if (!ok) {
          await Hu92Log.write(
            logDir,
            'Audio conversion returned false',
            'format=${audioFormat.ext}, src=$srcPath, out=$mp3Part',
            StackTrace.current,
          );
          throw Hu92Exception('فشل التحويل إلى ${audioFormat.ext.toUpperCase()}');
        }
        await File(mp3Part).rename(path);
      } else if (kind == 'yt_merge') {
        // جودة عالية: فيديو + صوت منفصلان ثم دمج بدون إعادة ترميز
        await _fetch(
          url: url,
          size: size,
          tag: tag,
          videoUrl: videoUrl,
          dest: vPath,
          logDir: logDir,
          onProgress: (r, t) => stage(0, 85, 'الفيديو', r, t),
          isCancelled: isCancelled,
        );
        await _fetch(
          url: audioUrl,
          size: audioSize,
          tag: audioTag,
          videoUrl: videoUrl,
          dest: aPath,
          logDir: logDir,
          onProgress: (r, t) => stage(85, 12, 'الصوت', r, t),
          isCancelled: isCancelled,
        );
        if (isCancelled()) throw const DownloadCancelled();
        send(98, 'جاري دمج الصوت والفيديو...', force: true);
        final ok = await _ch.invokeMethod<bool>(
            'mux', {'video': vPath, 'audio': aPath, 'out': partPath});
        if (ok != true) throw const Hu92Exception('فشل دمج الصوت والفيديو');
        await File(partPath).rename(path);
      } else if (kind == 'yt') {
        await _fetch(
          url: url,
          size: size,
          tag: tag,
          videoUrl: videoUrl,
          dest: partPath,
          logDir: logDir,
          onProgress: progress,
          isCancelled: isCancelled,
        );
        await File(partPath).rename(path);
      } else {
        // ملف عادي / صورة / فيديو مباشر من موقع
        await _fetch(
          url: url,
          size: 0,
          tag: null,
          videoUrl: null,
          dest: partPath,
          logDir: logDir,
          onProgress: progress,
          isCancelled: isCancelled,
        );
        await File(partPath).rename(path);
      }

      final fsize = await File(path).length();
      if ((type == 'video' || type == 'audio') && fsize < 1024) {
        throw const Hu92Exception('الملف المستلم غير صالح');
      }
      await _ch.invokeMethod(
          'finish', {'id': id, 'state': 'done', 'name': name, 'path': path});
    } catch (e, st) {
      final cancelled = _cancelled.contains(id) ||
          e is DownloadCancelled ||
          e is Hu92Cancelled ||
          (e is DioException && CancelToken.isCancel(e));
      if (!cancelled) {
        await Hu92Log.write(logDir, 'Job $id ($kind) failed', e, st);
      }
      // الاسم النهائي لم يكن موجوداً قبل المهمة، فحذفه عند الفشل آمن
      await _deleteQuiet(path);
      await _ch.invokeMethod('finish', {
        'id': id,
        'state': cancelled ? 'cancelled' : 'failed',
        'name': name,
        'reason': cancelled ? '' : _reason(e),
      });
    } finally {
      await _deleteQuiet(partPath);
      await _deleteQuiet(vPath);
      await _deleteQuiet(aPath);
      await _deleteQuiet(srcPath);
      await _deleteQuiet(mp3Part);
      _cancelled.remove(id);
    }
  }
}
