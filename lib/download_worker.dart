import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'extractor_engine.dart';

/// يعمل داخل خدمة الأندرويد (DownloadService) حتى لو أُغلقت اللوحة أو التطبيق.
/// يستقبل المهام من الكود الأصلي ويرسل التقدم للإشعارات.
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
    final sw = Stopwatch()..start();

    void progress(int received, int total) {
      final finished = total > 0 && received >= total;
      if (sw.elapsedMilliseconds < 700 && !finished) return;
      sw.reset();
      sw.start();
      final pct = total > 0 ? (received * 100 ~/ total) : -1;
      final text =
          total > 0 ? '${_mb(received)} / ${_mb(total)}' : _mb(received);
      _ch.invokeMethod('progress', {'id': id, 'pct': pct, 'text': text});
    }

    try {
      await _ch.invokeMethod(
          'progress', {'id': id, 'pct': -1, 'text': 'جاري التحضير...'});

      if (job['kind'] == 'yt_merge') {
        // جودة عالية: فيديو + صوت منفصلان ثم دمج بدون إعادة ترميز
        final vPath = '$path.v.part';
        final aPath = '$path.a.part';
        try {
          void forward(int base, int span, String label, int r, int t) {
            final finished = t > 0 && r >= t;
            if (sw.elapsedMilliseconds < 700 && !finished) return;
            sw.reset();
            sw.start();
            final pct = t > 0 ? base + (r * span ~/ t) : -1;
            _ch.invokeMethod('progress', {
              'id': id,
              'pct': pct,
              'text': '$label ${_mb(r)} / ${_mb(t)}',
            });
          }

          await ExtractorEngine.downloadYoutubeByTag(
            job['videoUrl'] as String,
            job['tag'] as int,
            vPath,
            onProgress: (r, t) => forward(0, 85, 'الفيديو', r, t),
            isCancelled: () => _cancelled.contains(id),
          );
          await ExtractorEngine.downloadYoutubeByTag(
            job['videoUrl'] as String,
            job['audioTag'] as int,
            aPath,
            onProgress: (r, t) => forward(85, 12, 'الصوت', r, t),
            isCancelled: () => _cancelled.contains(id),
          );
          await _ch.invokeMethod('progress', {
            'id': id,
            'pct': 98,
            'text': 'جاري دمج الصوت والفيديو...',
          });
          final ok = await _ch.invokeMethod<bool>(
              'mux', {'video': vPath, 'audio': aPath, 'out': path});
          if (ok != true) throw Exception('فشل دمج الصوت والفيديو');
        } finally {
          await _deleteQuiet(vPath);
          await _deleteQuiet(aPath);
        }
      } else if (job['kind'] == 'yt') {
        await ExtractorEngine.downloadYoutubeByTag(
          job['videoUrl'] as String,
          job['tag'] as int,
          path,
          onProgress: progress,
          isCancelled: () => _cancelled.contains(id),
        );
      } else {
        final token = CancelToken();
        _tokens[id] = token;
        await Dio().download(
          job['url'] as String,
          path,
          cancelToken: token,
          options: Options(headers: {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
            'Accept': '*/*',
          }),
          onReceiveProgress: progress,
        );
      }

      final size = await File(path).length();
      if ((type == 'video' || type == 'audio') && size < 5000) {
        throw Exception('الملف المستلم غير صالح');
      }
      await _ch.invokeMethod(
          'finish', {'id': id, 'state': 'done', 'name': name, 'path': path});
    } catch (e) {
      await _deleteQuiet(path);
      final cancelled = _cancelled.contains(id) ||
          e is DownloadCancelled ||
          (e is DioException && CancelToken.isCancel(e));
      await _ch.invokeMethod('finish', {
        'id': id,
        'state': cancelled ? 'cancelled' : 'failed',
        'name': name,
        'reason': cancelled ? '' : _reason(e),
      });
    } finally {
      _tokens.remove(id);
      _cancelled.remove(id);
    }
  }
}
