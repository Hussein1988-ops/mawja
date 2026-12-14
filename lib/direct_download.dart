import 'dart:io';
import 'extractor_engine.dart';

/// تحميل مباشر من رابط HTTP على شرائح (Range) بدون أي مكتبة خارجية.
/// يعمل داخل أي Isolate (مثل خدمة الخلفية) ويتحمّل روابط يوتيوب (googlevideo).
class DirectDownloader {
  static const String _chromeUA =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  static Future<void> download({
    required String url,
    required String path,
    int total = 0,
    String? userAgent,
    required void Function(int received, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    final agents = <String>[
      if (userAgent != null && userAgent.isNotEmpty) userAgent,
      _chromeUA,
    ];
    Object? lastError;
    for (final ua in agents) {
      try {
        await _once(url, path, total, ua, onProgress, isCancelled);
        return;
      } on DownloadCancelled {
        rethrow;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? Exception('فشل التحميل');
  }

  static Future<void> _once(
    String url,
    String path,
    int total,
    String ua,
    void Function(int, int) onProgress,
    bool Function() isCancelled,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 30);
    IOSink? sink;
    try {
      sink = File(path).openWrite();
      var received = 0;
      var length = total;
      const chunk = 9 * 1024 * 1024; // 9 ميغابايت لكل شريحة (يتفادى بطء يوتيوب)
      var useQueryRange = false;

      while (true) {
        if (isCancelled()) throw const DownloadCancelled();
        if (length > 0 && received >= length) break;

        final end = received + chunk - 1;
        final reqUrl = useQueryRange
            ? '$url${url.contains('?') ? '&' : '?'}range=$received-$end'
            : url;

        final req = await client.getUrl(Uri.parse(reqUrl));
        req.headers.set(HttpHeaders.userAgentHeader, ua);
        req.headers.set(HttpHeaders.acceptHeader, '*/*');
        req.headers.set(HttpHeaders.acceptLanguageHeader, 'en-US,en;q=0.9');
        if (!useQueryRange) {
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$received-$end');
        }
        final resp = await req.close();
        final code = resp.statusCode;

        if (code == 403 && !useQueryRange) {
          await resp.drain<void>();
          useQueryRange = true; // بعض الروابط ترفض هيدر Range وتقبل range في الرابط
          continue;
        }
        if (code != 200 && code != 206) {
          await resp.drain<void>();
          throw HttpException('HTTP $code');
        }

        final cr = resp.headers.value(HttpHeaders.contentRangeHeader);
        if (cr != null) {
          final m = RegExp(r'/(\d+)\s*$').firstMatch(cr);
          if (m != null) length = int.parse(m.group(1)!);
        } else if (code == 200 && length == 0 && resp.contentLength > 0) {
          length = resp.contentLength;
        }
        if (code == 200 && received > 0) {
          await resp.drain<void>();
          throw Exception('الخادم لا يدعم التحميل المقسّم');
        }

        var got = 0;
        await for (final data in resp) {
          if (isCancelled()) throw const DownloadCancelled();
          sink.add(data);
          received += data.length;
          got += data.length;
          onProgress(received, length);
        }
        await sink.flush();

        if (code == 200) break; // وصل الملف كله بطلب واحد
        if (got == 0) break;
        if (length == 0 && got < chunk) break; // آخر شريحة
      }
    } finally {
      await sink?.close();
      client.close(force: true);
    }
  }
}
