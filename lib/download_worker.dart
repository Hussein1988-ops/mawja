import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'extractor_engine.dart';
import 'mp3_converter.dart';

/// يعمل داخل خدمة الأندرويد (DownloadService) حتى لو أُغلقت اللوحة أو التطبيق.
/// يستقبل المهام من الكود الأصلي ويرسل التقدم للإشعارات.
/// أثناء التحميل يُكتب الملف باسم مؤقت (.part) ثم يُعاد تسميته عند الاكتمال.
class DownloadWorker {
  static const MethodChannel _ch = MethodChannel('mawja/dl_service');
  static final Map<int, CancelToken> _tokens = {};
  static final Set<int> _cancelled = {};

  static Future<void> start() async {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'enqueue') {
        final job = jsonDecode(call.arguments as String) as Map<String, dynamic>;
        _run(job); // بدون await: عدة تحميلات بنفس الوقت
      } else if (call.method == 'cancel') {
        final id = call.arguments as int;
        _cancelled.add(id);
        _tokens[id]?.cancel();
      }
      return null;
    });
    await _ch.invokeMethod('ready');
  }

  static String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

  static String _reason(Object e) {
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
    final t = e.toString();
    return t.length > 60 ? t.substring(0, 60) : t;
  }

  static Future<void> _deleteQuiet(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<void> _run(Map<String, dynamic> job) async {
    final int id = job['id'] as int;
    final String path = job['path'] as String;
    final String name = (job['name'] ?? '') as String;
    final String type = (job['type'] ?? '') as String;
    final String kind = (job['kind'] ?? 'http') as String;
    final bool toMp3 = job['toMp3'] == true;
    final int mp3Bitrate = (job['mp3Bitrate'] as num?)?.toInt() ?? 192;

    // ملفات مؤقتة (تُحذف دائماً في النهاية)
    final String partPath = '$path.part';
    final String vPath = '$path.v.part';
    final String aPath = '$path.a.part';
    final String srcPath = '$path.src.m4a';
    final String mp3Part = '$path.part.mp3';

    final sw = Stopwatch()..start();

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

      if (kind == 'yt' && toMp3) {
        // يوتيوب → m4a مؤقت → تحويل إلى MP3
        if (!Mp3Converter.supported) {
          throw Exception('التحويل إلى MP3 غير متاح');
        }
        await ExtractorEngine.downloadYoutubeByTag(
          job['videoUrl'] as String,
          job['tag'] as int,
          srcPath,
          onProgress: (r, t) => stage(0, 80, 'تحميل الصوت', r, t),
          isCancelled: () => _cancelled.contains(id),
        );
        send(80, 'جاري التحويل إلى MP3...', force: true);
        final ok = await Mp3Converter.convert(
          inputPath: srcPath,
          outputPath: mp3Part,
          bitrateKbps: mp3Bitrate,
          onProgress: (p) {
            final pct = 80 + (p * 19).round();
            send(pct.clamp(80, 99).toInt(), 'جاري التحويل إلى MP3...');
          },
          isCancelled: () => _cancelled.contains(id),
        );
        if (_cancelled.contains(id)) throw const DownloadCancelled();
        if (!ok) throw Exception('فشل التحويل إلى MP3');
        await File(mp3Part).rename(path);
      } else if (kind == 'yt_merge') {
        // جودة عالية: فيديو + صوت منفصلان ثم دمج بدون إعادة ترميز
        await ExtractorEngine.downloadYoutubeByTag(
          job['videoUrl'] as String,
          job['tag'] as int,
          vPath,
          onProgress: (r, t) => stage(0, 85, 'الفيديو', r, t),
          isCancelled: () => _cancelled.contains(id),
        );
        await ExtractorEngine.downloadYoutubeByTag(
          job['videoUrl'] as String,
          job['audioTag'] as int,
          aPath,
          onProgress: (r, t) => stage(85, 12, 'الصوت', r, t),
          isCancelled: () => _cancelled.contains(id),
        );
        send(98, 'جاري دمج الصوت والفيديو...', force: true);
        final ok = await _ch.invokeMethod<bool>(
            'mux', {'video': vPath, 'audio': aPath, 'out': partPath});
        if (ok != true) throw Exception('فشل دمج الصوت والفيديو');
        await File(partPath).rename(path);
      } else if (kind == 'yt') {
        await ExtractorEngine.downloadYoutubeByTag(
          job['videoUrl'] as String,
          job['tag'] as int,
          partPath,
          onProgress: progress,
          isCancelled: () => _cancelled.contains(id),
        );
        await File(partPath).rename(path);
      } else {
        final token = CancelToken();
        _tokens[id] = token;
        await Dio().download(
          job['url'] as String,
          partPath,
          cancelToken: token,
          options: Options(headers: {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
            'Accept': '*/*',
          }),
          onReceiveProgress: progress,
        );
        await File(partPath).rename(path);
      }

      final size = await File(path).length();
      if ((type == 'video' || type == 'audio') && size < 5000) {
        throw Exception('الملف المستلم غير صالح');
      }
      await _ch.invokeMethod(
          'finish', {'id': id, 'state': 'done', 'name': name, 'path': path});
    } catch (e) {
      final cancelled = _cancelled.contains(id) ||
          e is DownloadCancelled ||
          (e is DioException && CancelToken.isCancel(e));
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
      _tokens.remove(id);
      _cancelled.remove(id);
    }
  }
}
