import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  // مسارات تحميلات ما زالت جارية (لم يُنشأ ملفها بعد) تُعتبر محجوزة
  final reserved = DownloadsStore.records.value
      .where((r) => r.state != 'failed')
      .map((r) => r.path)
      .toSet();
  bool taken(String p) => File(p).existsSync() || reserved.contains(p);

  final first = '$folder$sep$name';
  if (!taken(first)) return first;
  final dot = name.lastIndexOf('.');
  final base = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  var i = 1;
  while (taken('$folder$sep${base}_$i$ext')) {
    i++;
  }
  return '$folder$sep${base}_$i$ext';
}

/// إظهار ملف داخل مجلده (سطح المكتب)
Future<void> showInFolder(String path) async {
  try {
    if (Platform.isWindows) {
      await Process.run('explorer.exe', ['/select,$path']);
    } else if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [File(path).parent.path]);
    }
  } catch (_) {}
}

/// فتح مجلد (سطح المكتب)
Future<void> openFolder(String dir) async {
  try {
    if (Platform.isWindows) {
      await Process.run('explorer.exe', [dir]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [dir]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [dir]);
    }
  } catch (_) {}
}

// ======================= سجل التحميلات (جارية + مكتملة) =======================
class DownloadRecord {
  final int id;
  final String title; // وصف الخيار (مثل: فيديو MP4 — 720p)
  final String name; // اسم الملف
  final String type; // video | audio | image | file
  final String path;
  final int time;
  String state; // active | done | failed
  double progress;
  String text;
  String? error;

  DownloadRecord({
    required this.id,
    required this.title,
    required this.name,
    required this.type,
    required this.path,
    required this.time,
    this.state = 'active',
    this.progress = 0,
    this.text = 'جاري التحضير...',
    this.error,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'name': name,
        'type': type,
        'path': path,
        'time': time,
        'state': state,
      };

  static DownloadRecord? fromJson(dynamic j) {
    try {
      final m = Map<String, dynamic>.from(j as Map);
      return DownloadRecord(
        id: (m['id'] as num).toInt(),
        title: (m['title'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        type: (m['type'] ?? 'file').toString(),
        path: (m['path'] ?? '').toString(),
        time: (m['time'] as num?)?.toInt() ?? 0,
        state: (m['state'] ?? 'active').toString(),
      );
    } catch (_) {
      return null;
    }
  }
}

class DownloadsStore {
  static final ValueNotifier<List<DownloadRecord>> records =
      ValueNotifier<List<DownloadRecord>>(<DownloadRecord>[]);

  static int _counter =
      (DateTime.now().millisecondsSinceEpoch ~/ 1000) % 100000000;
  static int nextId() => ++_counter;

  static void _emit() {
    records.value = List<DownloadRecord>.from(records.value);
  }

  static DownloadRecord? find(int id) {
    for (final r in records.value) {
      if (r.id == id) return r;
    }
    return null;
  }

  static Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      final keep = records.value
          .where((r) => r.state != 'failed')
          .map((r) => r.toJson())
          .toList();
      await p.setString('downloads_v1', jsonEncode(keep));
    } catch (_) {}
  }

  /// قراءة السجل المحفوظ ودمجه مع الموجود (يُستدعى عند الفتح والعودة للتطبيق)
  static Future<void> syncFromPrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final raw = p.getString('downloads_v1');
      if (raw != null) {
        final list = jsonDecode(raw) as List;
        final existing = records.value.map((r) => r.id).toSet();
        final merged = List<DownloadRecord>.from(records.value);
        for (final j in list) {
          final r = DownloadRecord.fromJson(j);
          if (r != null && !existing.contains(r.id)) merged.add(r);
        }
        records.value = merged;
      }
    } catch (_) {}
    reconcile();
  }

  static bool _hasFreshPart(String path, int id) {
    final names = <String>[
      '$path.$id.part',
      '$path.$id.v.part',
      '$path.$id.a.part',
      '$path.$id.src.m4a',
      '$path.$id.mp3.part',
    ];
    final now = DateTime.now();
    for (final n in names) {
      try {
        final f = File(n);
        if (f.existsSync() &&
            now.difference(f.lastModifiedSync()).inMinutes < 5) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  /// يطابق السجل مع الملفات الفعلية على الجهاز
  static void reconcile() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final out = <DownloadRecord>[];
    for (final r in records.value) {
      if (r.state == 'failed') {
        out.add(r); // الفاشلة تبقى ظاهرة حتى يخفيها المستخدم
        continue;
      }
      final exists = File(r.path).existsSync();
      if (r.state == 'done') {
        if (exists) out.add(r); // لو انحذف الملف نخفيه من القائمة
        continue;
      }
      // جاري
      if (exists) {
        r.state = 'done';
        r.progress = 1;
        out.add(r);
      } else if (_hasFreshPart(r.path, r.id) || now - r.time < 30000) {
        out.add(r);
      }
    }
    out.sort((a, b) => b.time.compareTo(a.time));
    records.value = out;
    _save();
  }

  static void add(DownloadRecord r) {
    records.value = <DownloadRecord>[r, ...records.value];
    _save();
  }

  static void update(int id, {double? progress, String? text}) {
    final r = find(id);
    if (r == null) return;
    if (progress != null) r.progress = progress;
    if (text != null) r.text = text;
    _emit();
  }

  static void markDone(int id) {
    final r = find(id);
    if (r == null) return;
    r.state = 'done';
    r.progress = 1;
    r.error = null;
    _emit();
    _save();
  }

  static void markFailed(int id, String err) {
    final r = find(id);
    if (r == null) return;
    r.state = 'failed';
    r.error = err;
    _emit();
    _save();
  }

  static void remove(int id, {bool deleteFile = false}) {
    final r = find(id);
    if (r != null && deleteFile) {
      try {
        final f = File(r.path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    records.value = records.value.where((x) => x.id != id).toList();
    _save();
  }

  static void clearDone({bool deleteFiles = false}) {
    if (deleteFiles) {
      for (final r in records.value) {
        if (r.state == 'done') {
          try {
            final f = File(r.path);
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        }
      }
    }
    records.value = records.value.where((x) => x.state != 'done').toList();
    _save();
  }

  /// أحداث قادمة من خدمة الأندرويد
  static void onServiceEvent(Map<String, dynamic> m) {
    final id = (m['id'] as num?)?.toInt();
    if (id == null) return;
    final state = (m['state'] ?? '').toString();
    switch (state) {
      case 'progress':
        final pct = (m['pct'] as num?)?.toInt() ?? -1;
        update(id,
            progress: pct >= 0 ? pct / 100.0 : 0.0,
            text: (m['text'] ?? '').toString());
        break;
      case 'done':
        markDone(id);
        break;
      case 'failed':
        markFailed(id, (m['reason'] ?? 'فشل التحميل').toString());
        break;
      case 'cancelled':
        remove(id);
        break;
    }
  }
}

// ======================= أندرويد: خدمة التحميل بالخلفية =======================
class BackgroundDownloads {
  static const MethodChannel _ch = MethodChannel('mawja/dl');
  static bool _inited = false;

  static bool get supported => Platform.isAndroid;

  /// يستقبل تقدم التحميل من الخدمة ويحدّث القائمة
  static void init() {
    if (!supported || _inited) return;
    _inited = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'event') {
        try {
          DownloadsStore.onServiceEvent(
              Map<String, dynamic>.from(call.arguments as Map));
        } catch (_) {}
      }
      return null;
    });
  }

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
    String? audioUrl,
    int size = 0,
    int audioSize = 0,
    bool toMp3 = false,
    int mp3Bitrate = 192,
  }) async {
    final id = DownloadsStore.nextId();
    DownloadsStore.add(DownloadRecord(
      id: id,
      title: title,
      name: name,
      type: type,
      path: path,
      time: DateTime.now().millisecondsSinceEpoch,
    ));
    final job = jsonEncode({
      'id': id,
      'kind': kind,
      'url': url,
      'audioUrl': audioUrl,
      'size': size,
      'audioSize': audioSize,
      'videoUrl': videoUrl,
      'tag': tag,
      'audioTag': audioTag,
      'toMp3': toMp3,
      'mp3Bitrate': mp3Bitrate,
      'path': path,
      'name': name,
      'type': type,
      'title': title,
    });
    try {
      final ok = (await _ch.invokeMethod<bool>('enqueue', job)) ?? false;
      if (!ok) DownloadsStore.remove(id);
      return ok;
    } catch (_) {
      DownloadsStore.remove(id);
      rethrow;
    }
  }

  static Future<void> cancel(int id) async {
    try {
      await _ch.invokeMethod('cancel', id);
    } catch (_) {}
  }
}

// ======================= ويندوز: تحميل داخل التطبيق (يكمل بعد إغلاق اللوحة) =======================
class InAppDownloads {
  static final Map<int, CancelToken> _tokens = <int, CancelToken>{};
  static final Set<int> _cancelled = <int>{};

  static void cancel(int id) {
    _cancelled.add(id);
    _tokens[id]?.cancel();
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
    final id = DownloadsStore.nextId();
    DownloadsStore.add(DownloadRecord(
      id: id,
      title: title,
      name: savedName,
      type: type,
      path: path,
      time: DateTime.now().millisecondsSinceEpoch,
    ));
    _run(id, title, type, url, path, savedName, source, onDone);
  }

  static Future<void> _run(
    int id,
    String title,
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
        final p = received / total;
        DownloadsStore.update(id,
            progress: p,
            text:
                '${(p * 100).toStringAsFixed(0)}%  •  ${mb(received)} / ${mb(total)}');
      } else {
        DownloadsStore.update(id, text: 'تم تحميل ${mb(received)}');
      }
    }

    try {
      if (source != null) {
        await ExtractorEngine.downloadFromSource(
          source,
          path,
          onProgress: progress,
          isCancelled: () => _cancelled.contains(id),
        );
      } else {
        final token = CancelToken();
        _tokens[id] = token;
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
        DownloadsStore.markFailed(id, 'الملف المستلم غير صالح (حجمه صغير جداً)');
        return;
      }
      DownloadsStore.markDone(id);
      onDone(savedName, type, title, path);
    } on DownloadCancelled {
      await _deleteQuiet(path);
      DownloadsStore.remove(id);
    } on DioException catch (e) {
      await _deleteQuiet(path);
      if (CancelToken.isCancel(e)) {
        DownloadsStore.remove(id);
      } else {
        DownloadsStore.markFailed(id, describeError(e));
      }
    } catch (e) {
      await _deleteQuiet(path);
      DownloadsStore.markFailed(id, describeError(e));
    } finally {
      _tokens.remove(id);
      _cancelled.remove(id);
    }
  }
}
