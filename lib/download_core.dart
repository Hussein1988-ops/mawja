import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'extractor_engine.dart';

String mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

String describeError(Object e) {
  if (e is DioException) {
    final code = e.response?.statusCode;
    if (code != null) return 'خطأ $code';
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'انتهت مهلة الاتصال';
      case DioExceptionType.connectionError:
        return 'تعذر الاتصال';
      default:
        return 'خطأ شبكة';
    }
  }
  final t = e.toString();
  return t.length > 60 ? t.substring(0, 60) : t;
}

String sanitizeName(String name) =>
    name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

/// مجلد الحفظ: أندرويد = Download/Mawja ، ويندوز = Downloads\Mawja
Future<String> getDownloadDirectory() async {
  if (Platform.isAndroid) {
    try {
      final dir = Directory('/storage/emulated/0/Download/Mawja');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final test = File('${dir.path}/.test');
      await test.writeAsString('1');
      await test.delete();
      return dir.path;
    } catch (_) {
      final ext = await getExternalStorageDirectory();
      if (ext != null) return ext.path;
    }
  } else {
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) {
        final dir = Directory('${dl.path}${Platform.pathSeparator}Mawja');
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir.path;
      }
    } catch (_) {}
  }
  final dir = await getApplicationDocumentsDirectory();
  return dir.path;
}

/// يمنع استبدال ملف موجود: يضيف _1 _2 ... للاسم
String uniquePath(String folder, String name) {
  final sep = Platform.pathSeparator;
  final first = '$folder$sep$name';
  if (!File(first).existsSync()) return first;
  final dot = name.lastIndexOf('.');
  final base = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  var i = 1;
  while (File('$folder$sep${base}_$i$ext').existsSync()) {
    i++;
  }
  return '$folder$sep${base}_$i$ext';
}

// ======================= أندرويد: خدمة التحميل بالخلفية =======================
class BackgroundDownloads {
  static const MethodChannel _ch = MethodChannel('mawja/dl');
  static int _counter =
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) % 100000000;

  static bool get supported => Platform.isAndroid;

  /// يرسل مهمة التحميل لخدمة الأندرويد (تكمل حتى لو أُغلقت اللوحة)
  static Future<bool> enqueue({
    required String kind, // yt | yt_merge | http
    required String url,
    required String path,
    required String name,
    required String type,
    required String title,
    String? videoUrl,
    int? tag,
    int? audioTag,
  }) async {
    final job = jsonEncode({
      'id': ++_counter,
      'kind': kind,
      'url': url,
      'videoUrl': videoUrl,
      'tag': tag,
      'audioTag': audioTag,
      'path': path,
      'name': name,
      'type': type,
      'title': title,
    });
    try {
      return (await _ch.invokeMethod<bool>('enqueue', job)) ?? false;
    } catch (_) {
      return false;
    }
  }
}

// ======================= ويندوز: تحميل داخل التطبيق (يكمل بعد إغلاق اللوحة) =======================
class ActiveDownload {
  final int id;
  final String title;
  final String path;
  double progress = 0;
  String text = 'جاري التحضير...';
  String? error;
  bool cancelled = false;
  CancelToken? token;
  ActiveDownload(this.id, this.title, this.path);
}

class InAppDownloads {
  static final ValueNotifier<List<ActiveDownload>> active =
      ValueNotifier<List<ActiveDownload>>(<ActiveDownload>[]);
  static int _seq = 0;

  static void _refresh() {
    active.value = List<ActiveDownload>.from(active.value);
  }

  static void dismiss(ActiveDownload d) {
    active.value = active.value.where((x) => x.id != d.id).toList();
  }

  static void cancel(ActiveDownload d) {
    d.cancelled = true;
    d.token?.cancel();
  }

  static Future<void> _deleteQuiet(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static void start({
    required String title,
    required String type,
    required String url,
    required String path,
    required String savedName,
    Object? source,
    required void Function(String name, String type, String title, String path)
        onDone,
  }) {
    final d = ActiveDownload(++_seq, title, path);
    active.value = <ActiveDownload>[...active.value, d];
    _run(d, type, url, path, savedName, source, onDone);
  }

  static Future<void> _run(
    ActiveDownload d,
    String type,
    String url,
    String path,
    String savedName,
    Object? source,
    void Function(String name, String type, String title, String path) onDone,
  ) async {
    final sw = Stopwatch()..start();

    void progress(int received, int total) {
      final finished = total > 0 && received >= total;
      if (sw.elapsedMilliseconds < 200 && !finished) return;
      sw.reset();
      sw.start();
      if (total > 0) {
        d.progress = received / total;
        d.text =
            '${(d.progress * 100).toStringAsFixed(0)}%  •  ${mb(received)} / ${mb(total)}';
      } else {
        d.text = 'تم تحميل ${mb(received)}';
      }
      _refresh();
    }

    try {
      if (source != null) {
        await ExtractorEngine.downloadFromSource(
          source,
          path,
          onProgress: progress,
          isCancelled: () => d.cancelled,
        );
      } else {
        final token = CancelToken();
        d.token = token;
        await Dio().download(
          url,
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
        await _deleteQuiet(path);
        d.error = 'الملف المستلم غير صالح (حجمه صغير جداً)';
        _refresh();
        return;
      }
      dismiss(d);
      onDone(savedName, type, d.title, path);
    } on DownloadCancelled {
      await _deleteQuiet(path);
      dismiss(d);
    } on DioException catch (e) {
      await _deleteQuiet(path);
      if (CancelToken.isCancel(e)) {
        dismiss(d);
      } else {
        d.error = describeError(e);
        _refresh();
      }
    } catch (e) {
      await _deleteQuiet(path);
      d.error = describeError(e);
      _refresh();
    }
  }
}
