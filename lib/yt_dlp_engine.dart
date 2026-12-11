import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'extractor_engine.dart';
import 'mp3_converter.dart';

/// محرك yt-dlp الاحتياطي المتقدم القابل للتحديث الذاتي
/// يعمل تلقائياً عند فشل أدوات الاستخراج الأساسية.
class YtDlpEngine {
  static const String _windowsReleaseApi =
      'https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest';

  static Future<File?> _windowsBinaryFile() async {
    if (!Platform.isWindows) return null;
    final dir = await getApplicationSupportDirectory();
    final binDir = Directory('${dir.path}${Platform.pathSeparator}yt_dlp_bin');
    if (!await binDir.exists()) {
      await binDir.create(recursive: true);
    }
    return File('${binDir.path}${Platform.pathSeparator}yt-dlp.exe');
  }

  /// هل المحرك جاهز للاستخدام على الجهاز الحالي؟
  static Future<bool> isReady() async {
    if (Platform.isWindows) {
      final exe = await _windowsBinaryFile();
      return exe != null && await exe.exists() && await exe.length() > 100000;
    }
    return false;
  }

  /// تحديث أو تنزيل نسخة yt-dlp أونلاين تلقائياً (ويندوز)
  static Future<bool> updateEngine() async {
    if (!Platform.isWindows) return false;
    final exe = await _windowsBinaryFile();
    if (exe == null) return false;

    try {
      if (await exe.exists()) {
        final res = await Process.run(
          exe.path,
          ['-U'],
          runInShell: true,
        ).timeout(const Duration(seconds: 90));
        if (res.exitCode == 0) return true;
      }

      final apiRes = await http
          .get(
            Uri.parse(_windowsReleaseApi),
            headers: {'User-Agent': 'Mawja-Downloader'},
          )
          .timeout(const Duration(seconds: 25));
      if (apiRes.statusCode != 200) return false;

      final data = jsonDecode(utf8.decode(apiRes.bodyBytes));
      final assets = data is Map ? data['assets'] : null;
      if (assets is! List) return false;

      String? downloadUrl;
      for (final asset in assets) {
        if (asset is Map && asset['name'] == 'yt-dlp.exe') {
          downloadUrl = asset['browser_download_url']?.toString();
          break;
        }
      }
      if (downloadUrl == null || downloadUrl.isEmpty) return false;

      final binRes = await http
          .get(Uri.parse(downloadUrl))
          .timeout(const Duration(seconds: 120));
      if (binRes.statusCode != 200 || binRes.bodyBytes.length < 100000) {
        return false;
      }

      await exe.writeAsBytes(binRes.bodyBytes, flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  static String _safeTitle(String t) {
    var s = t
        .replaceAll(RegExp(r'[\\/:*?"<>|\n\r]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s.length > 70) s = s.substring(0, 70).trim();
    return s.isEmpty ? 'Mawja' : s;
  }

  static String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

  /// استخراج تلقائي عبر yt-dlp كخط احتياطي عند تعثر الأدوات الأخرى
  static Future<ExtractResult?> extractFallback(String url) async {
    if (!Platform.isWindows) return null;

    var exe = await _windowsBinaryFile();
    if (exe == null) return null;

    // إذا لم يكن yt-dlp مثبتاً بعد، ننزله تلقائياً عند أول فشل استخراج
    if (!await exe.exists() || await exe.length() < 100000) {
      final downloaded = await updateEngine();
      if (!downloaded) return null;
      exe = await _windowsBinaryFile();
      if (exe == null || !await exe.exists()) return null;
    }

    dynamic info = await _runDumpJson(exe.path, url);
    if (info == null) {
      // محاولة تحديث yt-dlp تلقائياً وإعادة الاستخراج مرة ثانية
      final updated = await updateEngine();
      if (updated) {
        info = await _runDumpJson(exe.path, url);
      }
    }
    if (info is! Map) return null;

    final title = info['title']?.toString();
    final base = _safeTitle(title ?? 'Mawja');
    final formats = info['formats'];
    if (formats is! List) return null;

    final videos = <MediaOption>[];
    final audios = <MediaOption>[];
    final seenVideoHeights = <int>{};
    final seenAudioExts = <String>{};

    final sortedFormats = [];
    for (final f in formats) {
      if (f is Map && f['url'] is String) {
        sortedFormats.add(f);
      }
    }
    sortedFormats.sort((a, b) {
      final ha = (a['height'] is num) ? (a['height'] as num).toInt() : 0;
      final hb = (b['height'] is num) ? (b['height'] as num).toInt() : 0;
      return hb.compareTo(ha);
    });

    for (final f in sortedFormats) {
      final fUrl = f['url'].toString();
      if (!fUrl.startsWith('http')) continue;
      final ext = (f['ext'] ?? 'mp4').toString().toLowerCase();
      final vcodec = (f['vcodec'] ?? 'none').toString();
      final acodec = (f['acodec'] ?? 'none').toString();
      final height = (f['height'] is num) ? (f['height'] as num).toInt() : 0;
      final size = (f['filesize'] is num)
          ? (f['filesize'] as num).toInt()
          : ((f['filesize_approx'] is num)
              ? (f['filesize_approx'] as num).toInt()
              : 0);

      // فيديو يحتوي صوتاً وصورة معاً
      if (vcodec != 'none' && acodec != 'none' && height > 0) {
        if (!seenVideoHeights.add(height)) continue;
        videos.add(MediaOption(
          title: 'فيديو $ext — ${height}p (yt-dlp)',
          subtitle: size > 0 ? '${_mb(size)} • صوت وصورة' : 'صوت وصورة',
          type: 'video',
          url: fUrl,
          ext: ext,
          height: height,
          fileName: '$base [${height}p].$ext',
        ));
      } else if (vcodec == 'none' && acodec != 'none') {
        final audioExt = ext == 'mp4' ? 'm4a' : ext;
        if (!seenAudioExts.add(audioExt)) continue;
        final abr = (f['abr'] is num) ? (f['abr'] as num).round() : 0;
        audios.add(MediaOption(
          title: abr > 0
              ? 'صوت فقط ($audioExt) — $abr kbps (yt-dlp)'
              : 'صوت فقط ($audioExt) (yt-dlp)',
          subtitle: size > 0 ? _mb(size) : 'رابط صوت مباشر',
          type: 'audio',
          url: fUrl,
          ext: audioExt,
          audioFormat: audioExt,
          fileName: '$base.$audioExt',
        ));
      }
    }

    if (Mp3Converter.supported && audios.isNotEmpty) {
      final best = audios.first;
      audios.insert(
        0,
        MediaOption(
          title: 'صوت MP3 (تحويل تلقائي • yt-dlp)',
          subtitle: best.subtitle,
          type: 'audio',
          url: best.url,
          ext: 'mp3',
          audioFormat: 'mp3',
          fileName: '$base.mp3',
          toMp3: true,
        ),
      );
    }

    final images = <MediaOption>[];
    final thumb = info['thumbnail']?.toString();
    if (thumb != null && thumb.startsWith('http')) {
      images.add(MediaOption(
        title: 'تحميل الصورة المصغرة (Original)',
        subtitle: 'yt-dlp',
        type: 'image',
        url: thumb,
        ext: 'jpg',
        fileName: '$base.jpg',
      ));
    }

    if (videos.isEmpty && audios.isEmpty && images.isEmpty) return null;
    return ExtractResult(
      title: title,
      videos: videos,
      audios: audios,
      images: images,
    );
  }

  static Future<dynamic> _runDumpJson(String exePath, String url) async {
    try {
      final res = await Process.run(
        exePath,
        ['--dump-single-json', '--no-warnings', '--no-playlist', url],
        runInShell: true,
      ).timeout(const Duration(seconds: 45));
      if (res.exitCode != 0) return null;
      return jsonDecode(res.stdout.toString());
    } catch (_) {
      return null;
    }
  }
}
