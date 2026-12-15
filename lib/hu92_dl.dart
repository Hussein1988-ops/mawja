// ============================================================================
//  Hu92 DL — مكتبة التحميل الخاصة بتطبيق موجة
//  تعمل بـ Dart فقط (بدون أي إضافة أصلية) لذلك تشتغل بأمان داخل خدمة الخلفية.
//
//  المميزات:
//   • تحميل على قطع (Range) بحجم أقل من 10MB لتجنّب الخنق (throttling) من يوتيوب
//   • استئناف تلقائي من آخر بايت وصل عند انقطاع الاتصال (حتى 5 محاولات)
//   • مهلة ركود: إذا لم تصل بيانات لمدة 30 ثانية تُعاد المحاولة بدل التعليق للأبد
//   • إلغاء فوري، وتقدّم دقيق، وتحقق من الحجم النهائي
//   • سجل أخطاء (مع Stack Trace) في ملف داخل مجلد التحميلات لتسهيل التشخيص
// ============================================================================
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';

/// يُرمى عند إلغاء المستخدم
class Hu92Cancelled implements Exception {
  const Hu92Cancelled();
  @override
  String toString() => 'cancelled';
}

/// خطأ تحميل بسبب مفهوم للمستخدم
class Hu92Exception implements Exception {
  final String message;
  final int? statusCode;
  const Hu92Exception(this.message, {this.statusCode});
  @override
  String toString() => message;
}

typedef Hu92Progress = void Function(int received, int total);

/// ترويسات مناسبة للرابط (يوتيوب يربط الرابط بنوع العميل الذي أنتجه)
class Hu92Headers {
  static const _desktop =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  static const _uaTag = 'mawja_ua=';
  static const _hhTag = 'mawja_hh=';

  /// يزيل وسوم الترويسات (fragment) من الرابط قبل الطلب
  static String clean(String url) {
    final i = url.indexOf('#mawja_');
    return i < 0 ? url : url.substring(0, i);
  }

  static Map<String, String> forUrl(String url) {
    final uri = Uri.tryParse(url);
    final frag = uri?.fragment ?? '';
    // ترويسات yt-dlp الكاملة (الأدق دائماً)
    if (frag.startsWith(_hhTag) && frag.length > _hhTag.length) {
      try {
        final raw = utf8.decode(
            base64Url.decode(base64Url.normalize(frag.substring(_hhTag.length))));
        final j = jsonDecode(raw);
        if (j is Map) {
          final out = <String, String>{};
          j.forEach((k, v) {
            final key = k.toString();
            if (key.toLowerCase() == 'range') return;
            out[key] = v.toString();
          });
          out['Accept-Encoding'] = 'identity';
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }
    // User-Agent فقط (روابط InnerTube)
    if (frag.startsWith(_uaTag) && frag.length > _uaTag.length) {
      return {
        'User-Agent': frag.substring(_uaTag.length),
        'Accept': '*/*',
        'Accept-Encoding': 'identity',
      };
    }
    final host = uri?.host ?? '';
    final client = uri?.queryParameters['c'] ?? '';
    String ua = _desktop;
    if (host.contains('googlevideo.com')) {
      switch (client) {
        case 'ANDROID_VR':
          ua = 'com.google.android.apps.youtube.vr.oculus/1.65.10 '
              '(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';
          break;
        case 'ANDROID':
          ua = 'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';
          break;
        case 'IOS':
          ua = 'com.google.ios.youtube/20.10.4 '
              '(iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
          break;
        default:
          ua = _desktop;
      }
    }
    return {'User-Agent': ua, 'Accept': '*/*', 'Accept-Encoding': 'identity'};
  }
}

/// سجل أخطاء بسيط يُكتب بجانب التحميلات (آخر ~200KB فقط)
class Hu92Log {
  static Future<void> write(String dir, String title, Object e,
      [StackTrace? st]) async {
    try {
      final f = File('$dir${Platform.pathSeparator}mawja_log.txt');
      if (await f.exists() && await f.length() > 200 * 1024) {
        await f.writeAsString('');
      }
      final b = StringBuffer()
        ..writeln('[${DateTime.now().toIso8601String()}] $title')
        ..writeln('${e.runtimeType}: $e');
      if (st != null) b.writeln(st);
      b.writeln('----');
      await f.writeAsString(b.toString(), mode: FileMode.append, flush: true);
    } catch (_) {}
  }
}

class Hu92Downloader {
  /// حجم القطعة: أقل من 10MB حتى لا يخنق يوتيوب الاتصال
  static const int chunkSize = 9 * 1024 * 1024;
  static const int maxRetries = 5;
  static const Duration stall = Duration(seconds: 30);

  static Dio _dio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 40),
        followRedirects: true,
        validateStatus: (s) => s != null && s < 500,
      ));

  /// يحمّل [url] إلى [savePath]. يرمي Hu92Cancelled عند الإلغاء.
  /// [knownSize] إن كان معروفاً مسبقاً (يوتيوب يعطيه) يوفّر طلباً إضافياً.
  static Future<void> download({
    required String url,
    required String savePath,
    required Hu92Progress onProgress,
    required bool Function() isCancelled,
    int knownSize = 0,
    Map<String, String>? headers,
  }) async {
    final dio = _dio();
    final token = CancelToken();
    final h = {...Hu92Headers.forUrl(url), ...?headers};
    final cleanUrl = Hu92Headers.clean(url);

    // مراقب الإلغاء: يقطع الطلب الجاري فوراً
    final watcher = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (isCancelled() && !token.isCancelled) token.cancel('user');
    });

    RandomAccessFile? raf;
    try {
      raf = await File(savePath).open(mode: FileMode.write);
      var total = knownSize;
      var received = 0;
      var failures = 0;

      // لو الحجم غير معروف نسأل السيرفر بطلب Range صغير
      if (total <= 0) total = await _probeSize(dio, cleanUrl, h, token);

      while (true) {
        if (isCancelled()) throw const Hu92Cancelled();
        if (total > 0 && received >= total) break;

        final ranged = total > 0;
        final end = ranged
            ? (received + chunkSize - 1 < total
                ? received + chunkSize - 1
                : total - 1)
            : -1;
        final reqHeaders = {...h};
        if (ranged) reqHeaders['Range'] = 'bytes=$received-$end';

        try {
          final res = await dio.get<ResponseBody>(
            cleanUrl,
            cancelToken: token,
            options: Options(
              responseType: ResponseType.stream,
              headers: reqHeaders,
            ),
          );
          final code = res.statusCode ?? 0;
          if (code >= 400) {
            throw Hu92Exception('خطأ $code من السيرفر', statusCode: code);
          }
          // السيرفر تجاهل Range وأرسل الملف كاملاً
          final fullBody = ranged && code == 200;
          if (fullBody && received > 0) {
            // لا يمكن الاستئناف: نعيد من الصفر
            received = 0;
            await raf.setPosition(0);
            await raf.truncate(0);
          }

          final body = res.data!;
          await for (final chunk in body.stream.timeout(stall)) {
            if (isCancelled()) throw const Hu92Cancelled();
            await raf.writeFrom(chunk);
            received += chunk.length;
            onProgress(received, total);
          }

          failures = 0;
          if (!ranged || fullBody) {
            // تحميل بدفعة واحدة انتهى
            if (total <= 0) total = received;
            break;
          }
        } on Hu92Cancelled {
          rethrow;
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) throw const Hu92Cancelled();
          failures++;
          if (failures > maxRetries) {
            throw Hu92Exception(_dioReason(e),
                statusCode: e.response?.statusCode);
          }
          await _backoff(failures, isCancelled);
        } on TimeoutException {
          failures++;
          if (failures > maxRetries) {
            throw const Hu92Exception('توقف وصول البيانات (انتهت المهلة)');
          }
          await _backoff(failures, isCancelled);
        } on SocketException {
          failures++;
          if (failures > maxRetries) {
            throw const Hu92Exception('انقطع الاتصال بالإنترنت');
          }
          await _backoff(failures, isCancelled);
        } on HttpException {
          failures++;
          if (failures > maxRetries) {
            throw const Hu92Exception('انقطع الاتصال بالسيرفر');
          }
          await _backoff(failures, isCancelled);
        } on Hu92Exception catch (e) {
          // 403/404/410: الرابط منتهي أو مرفوض — لا فائدة من التكرار
          if (e.statusCode != null &&
              e.statusCode! >= 400 &&
              e.statusCode! < 500 &&
              e.statusCode != 429 &&
              e.statusCode != 408) {
            rethrow;
          }
          failures++;
          if (failures > maxRetries) rethrow;
          await _backoff(failures, isCancelled);
        }
      }

      await raf.flush();
      if (total > 0 && received < total) {
        throw Hu92Exception('الملف ناقص ($received من $total بايت)');
      }
      onProgress(received, total > 0 ? total : received);
    } finally {
      watcher.cancel();
      try {
        await raf?.close();
      } catch (_) {}
      dio.close(force: true);
    }
  }

  static Future<void> _backoff(int attempt, bool Function() isCancelled) async {
    final ms = 800 * (1 << (attempt - 1)); // 0.8s, 1.6s, 3.2s ...
    final until = DateTime.now().add(Duration(milliseconds: ms));
    while (DateTime.now().isBefore(until)) {
      if (isCancelled()) throw const Hu92Cancelled();
      await Future.delayed(const Duration(milliseconds: 200));
    }
  }

  static Future<int> _probeSize(Dio dio, String url, Map<String, String> h,
      CancelToken token) async {
    try {
      final res = await dio.get<ResponseBody>(
        url,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          headers: {...h, 'Range': 'bytes=0-0'},
        ),
      );
      final code = res.statusCode ?? 0;
      int result = 0;
      if (code == 206) {
        final cr = res.headers.value('content-range'); // bytes 0-0/12345
        final slash = cr?.lastIndexOf('/') ?? -1;
        if (cr != null && slash > 0) {
          result = int.tryParse(cr.substring(slash + 1)) ?? 0;
        }
      } else if (code == 200) {
        result = int.tryParse(res.headers.value('content-length') ?? '') ?? 0;
      }
      // نغلق الجسم بدون قراءته
      try {
        await res.data!.stream.listen((_) {}).cancel();
      } catch (_) {}
      return result;
    } catch (_) {
      return 0;
    }
  }

  static String _dioReason(DioException e) {
    final code = e.response?.statusCode;
    if (code != null) return 'خطأ $code من السيرفر';
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'انتهت مهلة الاتصال';
      case DioExceptionType.connectionError:
        return 'تعذر الاتصال بالإنترنت';
      default:
        return 'خطأ شبكة';
    }
  }
}
