import 'dart:convert';
import 'dart:io';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'hu92_dl.dart' show Hu92Headers;
import 'innertube.dart' as it;
import 'mp3_converter.dart';
import 'remote_extractors.dart';
import 'yt_dlp_engine.dart';

/// يُرمى عندما يلغي المستخدم التحميل
class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

/// ستريم برابط مباشر (من yt-dlp) يُستخدم كصوت للدمج مع الفيديو
class DirectStream {
  final String url;
  final int size;
  const DirectStream(this.url, this.size);
}

/// خيار تحميل واحد (فيديو / صوت / صورة / ملف)
class MediaOption {
  final String title;
  final String subtitle;
  final String type; // video | audio | image | file
  final String url;
  final String ext;
  final int height;
  final String? fileName; // الاسم الأصلي للملف (للملفات والبرامج)
  final Object? source; // مصدر المكتبة (يوتيوب): يُحمَّل عبر المكتبة نفسها
  final Object? mergeAudio; // ستريم صوت يُدمج مع الفيديو (جودات عالية)
  final bool toMp3; // تحويل الصوت إلى MP3 بعد التحميل
  final String? audioFormat; // صيغة الصوت المطلوبة (mp3, m4a, opus, ...)
  final int size; // الحجم بالبايت (0 = غير معروف)

  const MediaOption({
    required this.title,
    required this.subtitle,
    required this.type,
    required this.url,
    required this.ext,
    this.height = 0,
    this.fileName,
    this.source,
    this.mergeAudio,
    this.toMp3 = false,
    this.audioFormat,
    this.size = 0,
  });
}

class ExtractResult {
  final String? title;
  final List<MediaOption> videos;
  final List<MediaOption> audios;
  final List<MediaOption> images;
  final List<MediaOption> files;

  ExtractResult({
    this.title,
    this.videos = const [],
    this.audios = const [],
    this.images = const [],
    this.files = const [],
  });

  bool get isEmpty =>
      videos.isEmpty && audios.isEmpty && images.isEmpty && files.isEmpty;
}

class _PageInfo {
  final String? title;
  final String? thumb;
  final List<String> videos;
  _PageInfo(this.title, this.thumb, this.videos);
}

/// المحرّك الداخلي مع مزوّدات متعددة وقواعد سحابية ومحرك yt-dlp الاحتياطي
class ExtractorEngine {
  /// آخر أخطاء الاستخراج (تظهر بالواجهة للتشخيص)
  static final List<String> debugErrors = [];
  static void logError(String m) => _logErr(m);
  /// يمسح كاش النتائج (بعد تحديث المحرك أو تغيير حساب إنستغرام)
  static void clearCache() => _resultCache.clear();
  static void _logErr(String m) {
    // ignore: avoid_print
    print(m);
    debugErrors.add(m.length > 160 ? m.substring(0, 160) : m);
  }

  // كاش لنتائج الاستخراج (10 دقائق) + منع تكرار نفس الطلب إذا كان قيد التنفيذ
  static final Map<String, MapEntry<DateTime, ExtractResult>> _resultCache = {};
  static final Map<String, Future<ExtractResult>> _inflight = {};

  static Future<ExtractResult> extract(String url) {
    final key = url.trim();
    final c = _resultCache[key];
    if (c != null && DateTime.now().difference(c.key).inMinutes < 10) {
      return Future.value(c.value);
    }
    final running = _inflight[key];
    if (running != null) return running;
    final f = _extractImpl(url)
        .timeout(const Duration(seconds: 100), onTimeout: () {
      _logErr('extract: timeout 100s');
      return ExtractResult();
    }).then((res) {
      if (!res.isEmpty && (res.videos.isNotEmpty || res.audios.isNotEmpty)) {
        _resultCache[key] = MapEntry(DateTime.now(), res);
      }
      return res;
    }).whenComplete(() {
      // مهم: بدون return — remove يرجع نفس الـFuture فيصير الانتظار على نفسه للأبد
      _inflight.remove(key);
    });
    _inflight[key] = f;
    return f;
  }

  static Future<ExtractResult> _extractImpl(String url) async {
    final clean = url.trim();
    final lower = clean.toLowerCase();
    debugErrors.clear();

    // 1) يوتيوب: yt-dlp أولاً مباشرة (بدون انتظار تحميل الإعدادات البعيدة)
    if (lower.contains('youtube.com') || lower.contains('youtu.be')) {
      return _youtubeWithRecovery(clean);
    }

    await RemoteExtractors.getConfig();

    // 2) رابط ملف مباشر بامتداد معروف
    final direct = _direct(clean);
    if (direct != null) return direct;

    // إنستغرام: الصفحة العامة تعطي صورة الغلاف فقط، لذلك نجرب yt-dlp أولاً
    // (ويستخدم حساب إنستغرام المربوط من زر ⚙ إن وُجد)
    if (lower.contains('instagram.com')) {
      final ig = await YtDlpEngine.extractFallback(clean);
      if (ig != null && (ig.videos.isNotEmpty || ig.audios.isNotEmpty)) {
        return ig;
      }
      _logErr('إنستغرام: لم يُستخرج فيديو. إن كان يتطلب دخولاً فاربط حسابك '
          'من زر ⚙ أعلى الشاشة الرئيسية.');
    }

    // 3) مواقع لها مزوّد خاص (تيك توك، X، فيميو، تيليجرام)
    if (_hasDedicatedProvider(lower)) {
      final site = await _siteProvider(clean, lower);
      if (site != null && !site.isEmpty) return site;
    }

    // 4) رابط مباشر بدون امتداد (نفحص نوع الملف)
    if (!_isFacebook(lower)) {
      final probed = await _probe(clean);
      if (probed != null && !probed.isEmpty) return probed;
    }

    // 5) استرداد عبر صفحة الويب العامة
    final web = await _webPage(clean);
    if (!web.isEmpty) return web;

    // 6) المحرك الاحتياطي yt-dlp عند فشل كل الأدوات السابقة
    final ytdlpFallback = await YtDlpEngine.extractFallback(clean);
    if (ytdlpFallback != null && !ytdlpFallback.isEmpty) {
      return ytdlpFallback;
    }

    return web;
  }

  static bool _hasDedicatedProvider(String lower) =>
      lower.contains('tiktok.com') ||
      RegExp(r'https?://(www\.|mobile\.)?(twitter|x)\.com/').hasMatch(lower) ||
      lower.contains('vimeo.com/') ||
      lower.contains('t.me/');

  static bool _isFacebook(String lower) =>
      lower.contains('facebook.com') ||
      lower.contains('fb.watch') ||
      lower.contains('fb.com');

  static String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

  static String? _extractYoutubeId(String url) {
    try {
      return VideoId(url).value;
    } catch (_) {}
    final m1 = RegExp(r'youtu\.be/([A-Za-z0-9_-]{6,})').firstMatch(url);
    if (m1 != null) return m1.group(1);
    final m2 = RegExp(r'[?&]v=([A-Za-z0-9_-]{6,})').firstMatch(url);
    if (m2 != null) return m2.group(1);
    final m3 = RegExp(r'/shorts/([A-Za-z0-9_-]{6,})').firstMatch(url);
    if (m3 != null) return m3.group(1);
    return null;
  }

  // ------------------------- تحميل عبر مكتبة يوتيوب -------------------------
  static Future<void> downloadFromSource(
    Object source,
    String path, {
    required void Function(int received, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    if (source is! StreamInfo) {
      throw Exception('unsupported source');
    }
    final yt = YoutubeExplode();
    IOSink? sink;
    try {
      sink = File(path).openWrite();
      final total = source.size.totalBytes;
      var received = 0;
      await for (final chunk in yt.videos.streamsClient.get(source)) {
        if (isCancelled()) throw const DownloadCancelled();
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, total);
      }
      await sink.flush();
    } finally {
      await sink?.close();
      yt.close();
    }
  }

  static int? streamTag(Object source) =>
      source is StreamInfo ? source.tag : null;

  static String? streamUrl(Object source) => source is StreamInfo
      ? source.url.toString()
      : (source is DirectStream ? source.url : null);

  static int streamSize(Object source) => source is StreamInfo
      ? source.size.totalBytes
      : (source is DirectStream ? source.size : 0);

  static Future<void> downloadYoutubeByTag(
    String videoUrl,
    int tag,
    String path, {
    required void Function(int received, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    final yt = YoutubeExplode();
    IOSink? sink;
    try {
      final manifest = await _getManifestRobust(yt, VideoId(videoUrl));
      StreamInfo? info;
      for (final s in manifest.streams) {
        if (s.tag == tag) {
          info = s;
          break;
        }
      }
      if (info == null) throw Exception('الجودة غير متاحة الآن');
      sink = File(path).openWrite();
      final total = info.size.totalBytes;
      var received = 0;
      await for (final chunk in yt.videos.streamsClient.get(info)) {
        if (isCancelled()) throw const DownloadCancelled();
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, total);
      }
      await sink.flush();
    } finally {
      await sink?.close();
      yt.close();
    }
  }

  // ------------------------- يوتيوب + مزوّدات بديلة + استرداد -------------------------
  static String _safeTitle(String t) {
    var s = t
        .replaceAll(RegExp(r'[\\/:*?"<>|\n\r]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s.length > 70) s = s.substring(0, 70).trim();
    return s.isEmpty ? 'Mawja' : s;
  }

  // عملاء يوتيوب بالترتيب: كل واحد يُجرَّب إذا فشل اللي قبله
  static final List<List<YoutubeApiClient>> _ytClientSets = [
    [YoutubeApiClient.androidVr],
    [YoutubeApiClient.ios],
    [YoutubeApiClient.tv],
  ];

  static Future<StreamManifest> _getManifestRobust(
      YoutubeExplode yt, VideoId id) async {
    Object? lastErr;
    for (final clients in _ytClientSets) {
      try {
        final m = await yt.videos.streamsClient
            .getManifest(id, ytClients: clients)
            .timeout(const Duration(seconds: 8));
        if (m.streams.isNotEmpty) return m;
      } catch (e) {
        lastErr = e;
        // ignore: avoid_print
        _logErr('client ${clients.first}: $e');
      }
    }
    // محاولة أخيرة بالإعدادات الافتراضية للمكتبة
    try {
      return await yt.videos.streamsClient
          .getManifest(id)
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      // ignore: avoid_print
      _logErr('default: $e');
      rethrow;
    }
  }

  /// يتأكد أن رابط googlevideo يقبل التحميل فعلاً (بنفس ترويسات المُحمِّل)
  /// حتى لا نعرض خيارات تفشل بـ403 بعد الضغط عليها
  static Future<bool> _urlAccepts(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await c.getUrl(Uri.parse(url));
      Hu92Headers.forUrl(url).forEach((k, v) => req.headers.set(k, v));
      req.headers.set('Range', 'bytes=0-0');
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final ok = resp.statusCode == 200 || resp.statusCode == 206;
      await resp.drain<void>().timeout(const Duration(seconds: 3),
          onTimeout: () {});
      if (!ok) _logErr('[1] probe HTTP ${resp.statusCode}');
      return ok;
    } catch (e) {
      _logErr('[1] probe error: $e');
      return false;
    } finally {
      c.close(force: true);
    }
  }

  /// استخراج مباشر عبر InnerTube (عملاء أندرويد) — روابط جاهزة بدون JS
  static Future<ExtractResult?> _youtubeInnerTube(String url) async {
    final id = _extractYoutubeId(url);
    if (id == null || id.isEmpty) return null;
    final info =
        await it.InnerTube.fetch(id).timeout(const Duration(seconds: 15));
    if (info == null || info.streams.isEmpty) return null;

    final base = _safeTitle(info.title);
    final videos = <MediaOption>[];
    final audios = <MediaOption>[];
    final seen = <int>{};

    // 1) فيديو مدمج (صوت + صورة)
    final muxed = info.streams
        .where((s) => s.hasVideo && s.hasAudio && s.height > 0)
        .toList()
      ..sort((a, b) => b.height.compareTo(a.height));
    final muxedHeights = <int>{};
    for (final s in muxed) {
      muxedHeights.add(s.height);
      if (!seen.add(s.height)) continue;
      final ext = s.isWebm ? 'webm' : 'mp4';
      videos.add(MediaOption(
        title: 'فيديو ${ext.toUpperCase()} — ${s.height}p',
        subtitle: s.size > 0 ? '${_mb(s.size)} • صوت وصورة' : 'صوت وصورة',
        type: 'video',
        url: s.url,
        ext: ext,
        height: s.height,
        fileName: '$base [${s.height}p].$ext',
        size: s.size,
      ));
    }

    // 2) أفضل صوت m4a (للدمج وللتحويل)
    final audioOnly = info.streams
        .where((s) => !s.hasVideo && s.hasAudio)
        .toList()
      ..sort((a, b) => b.bitrate.compareTo(a.bitrate));
    final m4a = audioOnly.where((s) => s.isMp4).toList();
    final bestAudio = m4a.isNotEmpty
        ? m4a.first
        : (audioOnly.isNotEmpty ? audioOnly.first : null);

    // 3) جودات عالية: فيديو H.264 بدون صوت + صوت m4a (دمج بالخدمة)
    if (m4a.isNotEmpty) {
      final merge = DirectStream(m4a.first.url, m4a.first.size);
      final vOnly = info.streams
          .where((s) =>
              s.hasVideo &&
              !s.hasAudio &&
              s.isMp4 &&
              s.codecs.toLowerCase().startsWith('avc') &&
              s.height > 0)
          .toList()
        ..sort((a, b) {
          final c = b.height.compareTo(a.height);
          return c != 0 ? c : b.bitrate.compareTo(a.bitrate);
        });
      for (final v in vOnly) {
        if (muxedHeights.contains(v.height)) continue;
        if (!seen.add(v.height)) continue;
        final total = v.size > 0 && m4a.first.size > 0
            ? v.size + m4a.first.size
            : 0;
        videos.add(MediaOption(
          title: 'فيديو MP4 — ${v.height}p (جودة عالية)',
          subtitle: total > 0
              ? '${_mb(total)} • دمج الصوت تلقائياً'
              : 'دمج الصوت تلقائياً',
          type: 'video',
          url: v.url,
          ext: 'mp4',
          height: v.height,
          fileName: '$base [${v.height}p].mp4',
          mergeAudio: merge,
          size: v.size,
        ));
      }
    }
    videos.sort((a, b) => b.height.compareTo(a.height));

    // 4) خيارات الصوت
    if (bestAudio != null && Mp3Converter.supported) {
      final sz = bestAudio.size > 0 ? '${_mb(bestAudio.size)} تقريباً' : '';
      audios.add(MediaOption(
        title: 'صوت MP3 (تحويل تلقائي)',
        subtitle: 'يُحمَّل بأفضل جودة ثم يُحوَّل • $sz',
        type: 'audio',
        url: bestAudio.url,
        ext: 'mp3',
        audioFormat: 'mp3',
        fileName: '$base.mp3',
        toMp3: true,
        size: bestAudio.size,
      ));
      audios.add(MediaOption(
        title: 'صوت OPUS (تحويل صوتي)',
        subtitle: 'صوت مضغوط عالي الكفاءة • $sz',
        type: 'audio',
        url: bestAudio.url,
        ext: 'opus',
        audioFormat: 'opus',
        fileName: '$base.opus',
        size: bestAudio.size,
      ));
    }
    final seenA = <String>{};
    for (final a in audioOnly) {
      final ext = a.isMp4 ? 'm4a' : 'webm';
      if (!seenA.add(ext)) continue;
      final kbps = (a.bitrate / 1000).round();
      audios.add(MediaOption(
        title: kbps > 0 ? 'صوت فقط ($ext) — $kbps kbps' : 'صوت فقط ($ext)',
        subtitle: a.size > 0 ? _mb(a.size) : 'رابط صوت مباشر',
        type: 'audio',
        url: a.url,
        ext: ext,
        audioFormat: ext,
        fileName: '$base.$ext',
        size: a.size,
      ));
    }

    final images = <MediaOption>[];
    final th = info.thumbnail;
    if (th != null && th.startsWith('http')) {
      images.add(MediaOption(
        title: 'تحميل الصورة المصغرة (Original)',
        subtitle: 'حفظ مباشر إلى مجلد التحميلات',
        type: 'image',
        url: th,
        ext: 'jpg',
        fileName: '$base.jpg',
      ));
    }

    // فحص رابط واحد: إن رفضه يوتيوب (403) نترك هذا المسار وننتقل لـyt-dlp
    final probeUrl = bestAudio?.url ??
        (muxed.isNotEmpty ? muxed.first.url : null);
    if (probeUrl != null && !await _urlAccepts(probeUrl)) {
      return null;
    }

    final res = ExtractResult(
        title: info.title, videos: videos, audios: audios, images: images);
    return res.isEmpty ? null : res;
  }

  static Future<ExtractResult> _youtubeWithRecovery(String url) async {
    final sw = Stopwatch()..start();
    // 1) yt-dlp أولاً: روابطه هي اللي ثبت أن مُحمِّل Hu92 يقبلها
    _logErr('[1] yt-dlp start');
    final ytdlpFirst = await YtDlpEngine.extractFallback(url);
    _logErr('[1] yt-dlp done ${sw.elapsed.inSeconds}s '
        'v=${ytdlpFirst?.videos.length ?? 0} a=${ytdlpFirst?.audios.length ?? 0}');
    if (ytdlpFirst == null ||
        (ytdlpFirst.videos.isEmpty && ytdlpFirst.audios.isEmpty) ||
        ytdlpFirst.audios.isEmpty) {
      _logErr('[1] ${await YtDlpEngine.info()}');
    }
    // نقبل النتيجة فقط إذا فيها فيديو/صوت (الصورة المصغرة وحدها ما تكفي)
    if (ytdlpFirst != null &&
        (ytdlpFirst.videos.isNotEmpty || ytdlpFirst.audios.isNotEmpty)) {
      return ytdlpFirst;
    }

    // 2) InnerTube المباشر (مع فحص الرابط قبل العرض حتى لا نعرض خيارات 403)
    _logErr('[2] innertube start');
    try {
      final fast = await _youtubeInnerTube(url);
      if (fast != null && (fast.videos.isNotEmpty || fast.audios.isNotEmpty)) {
        _logErr('[2] innertube OK ${sw.elapsed.inSeconds}s');
        return fast;
      }
      _logErr('[2] innertube empty ${sw.elapsed.inSeconds}s');
    } catch (e) {
      _logErr('[2] innertube fail ${sw.elapsed.inSeconds}s: $e');
    }

    // باقي المزوّدات القديمة: لا تتجاوز 25 ثانية بالمجموع
    return _youtubeFallbacks(url).timeout(
      const Duration(seconds: 25),
      onTimeout: () {
        _logErr('fallbacks: timeout 25s');
        return ExtractResult();
      },
    );
  }

  static Future<ExtractResult> _youtubeFallbacks(String url) async {
    await RemoteExtractors.getConfig();

    // 1) المحاولة الأساسية عبر youtube_explode_dart
    try {
      final res = await _youtube(url);
      if (!res.isEmpty) return res;
    } catch (e) {
      // ignore: avoid_print
      _logErr('explode: $e');
    }

    final videoId = _extractYoutubeId(url);

    // 2) محاولة عبر مزوّدات Piped القابلة للتحديث من extractors.json
    if (videoId != null && videoId.isNotEmpty) {
      final pipedRes = await _youtubeFromPiped(videoId);
      if (pipedRes != null && !pipedRes.isEmpty) return pipedRes;

      // 3) محاولة عبر مزوّدات Invidious القابلة للتحديث من extractors.json
      final invRes = await _youtubeFromInvidious(videoId);
      if (invRes != null && !invRes.isEmpty) return invRes;
    }

    // 4) محاولة عبر yt-dlp (عند توفره على المنصة)

    // 5) استرداد العنوان والصورة المصغرة عبر oEmbed كحد أدنى
    try {
      final oembedUrl = await RemoteExtractors.youtubeOembedUrl(url);
      final res = await http
          .get(Uri.parse(oembedUrl))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        if (data is Map) {
          final title = data['title']?.toString();
          final thumb = data['thumbnail_url']?.toString();
          final images = <MediaOption>[];
          if (thumb != null && thumb.startsWith('http')) {
            images.add(MediaOption(
              title: 'تحميل الصورة المصغرة (Original)',
              subtitle: 'تم الاسترداد عبر oEmbed',
              type: 'image',
              url: thumb,
              ext: 'jpg',
              fileName: '${_safeTitle(title ?? 'Mawja')}.jpg',
            ));
          }
          if (images.isNotEmpty) {
            return ExtractResult(title: title, images: images);
          }
        }
      }
    } catch (_) {}

    return ExtractResult(title: 'Mawja');
  }

  static Future<ExtractResult?> _youtubeFromPiped(String videoId) async {
    final instances = await RemoteExtractors.youtubePipedInstances();
    for (final rawBase in instances) {
      final baseUrl = rawBase.endsWith('/')
          ? rawBase.substring(0, rawBase.length - 1)
          : rawBase;
      try {
        final res = await http
            .get(Uri.parse('$baseUrl/streams/$videoId'))
            .timeout(const Duration(seconds: 5));
        if (res.statusCode != 200) {
          _logErr('piped ${Uri.parse(baseUrl).host}: ${res.statusCode}');
          continue;
        }
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is! Map) continue;

        final title = decoded['title']?.toString();
        final baseName = _safeTitle(title ?? 'Mawja');
        final videos = <MediaOption>[];
        final audios = <MediaOption>[];
        final seenV = <int>{};
        final seenA = <String>{};

        final vStreams = decoded['videoStreams'];
        if (vStreams is List) {
          final list = [];
          for (final item in vStreams) {
            if (item is Map && item['url'] is String) list.add(item);
          }
          list.sort((a, b) {
            final ha = (a['height'] is num) ? (a['height'] as num).toInt() : 0;
            final hb = (b['height'] is num) ? (b['height'] as num).toInt() : 0;
            return hb.compareTo(ha);
          });
          for (final item in list) {
            final h = (item['height'] is num) ? (item['height'] as num).toInt() : 0;
            if (h <= 0 || !seenV.add(h)) continue;
            final ext = (item['format'] ?? 'MP4').toString().toLowerCase().contains('webm')
                ? 'webm'
                : 'mp4';
            videos.add(MediaOption(
              title: 'فيديو ${ext.toUpperCase()} — ${h}p (Piped)',
              subtitle: 'رابط مباشر',
              type: 'video',
              url: item['url'].toString(),
              ext: ext,
              height: h,
              fileName: '$baseName [${h}p].$ext',
            ));
          }
        }

        final aStreams = decoded['audioStreams'];
        if (aStreams is List) {
          for (final item in aStreams) {
            if (item is! Map || item['url'] is! String) continue;
            final mime = (item['mimeType'] ?? '').toString().toLowerCase();
            final ext = mime.contains('mp4') || mime.contains('m4a')
                ? 'm4a'
                : (mime.contains('opus') ? 'opus' : 'webm');
            if (!seenA.add(ext)) continue;
            final bitrate = (item['bitrate'] is num)
                ? ((item['bitrate'] as num) / 1000).round()
                : 0;
            audios.add(MediaOption(
              title: bitrate > 0
                  ? 'صوت فقط ($ext) — $bitrate kbps (Piped)'
                  : 'صوت فقط ($ext) (Piped)',
              subtitle: 'رابط صوت مباشر',
              type: 'audio',
              url: item['url'].toString(),
              ext: ext,
              audioFormat: ext,
              fileName: '$baseName.$ext',
            ));
          }
        }

        final images = <MediaOption>[];
        final thumb = decoded['thumbnailUrl']?.toString();
        if (thumb != null && thumb.startsWith('http')) {
          images.add(MediaOption(
            title: 'تحميل الصورة المصغرة (Original)',
            subtitle: 'Piped',
            type: 'image',
            url: thumb,
            ext: 'jpg',
            fileName: '$baseName.jpg',
          ));
        }

        final result = ExtractResult(
          title: title,
          videos: videos,
          audios: audios,
          images: images,
        );
        if (videos.isNotEmpty || audios.isNotEmpty) return result;
      } catch (_) {}
    }
    return null;
  }

  static Future<ExtractResult?> _youtubeFromInvidious(String videoId) async {
    final instances = await RemoteExtractors.youtubeInvidiousInstances();
    for (final rawBase in instances) {
      final baseUrl = rawBase.endsWith('/')
          ? rawBase.substring(0, rawBase.length - 1)
          : rawBase;
      try {
        final res = await http
            .get(Uri.parse('$baseUrl/api/v1/videos/$videoId'))
            .timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) continue;
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is! Map) continue;

        final title = decoded['title']?.toString();
        final baseName = _safeTitle(title ?? 'Mawja');
        final videos = <MediaOption>[];
        final audios = <MediaOption>[];
        final seenV = <int>{};
        final seenA = <String>{};

        final fmtStreams = decoded['formatStreams'];
        if (fmtStreams is List) {
          for (final item in fmtStreams) {
            if (item is! Map || item['url'] is! String) continue;
            final resLabel = (item['resolution'] ?? '').toString();
            final h = int.tryParse(resLabel.replaceAll('p', '')) ?? 0;
            if (h <= 0 || !seenV.add(h)) continue;
            final ext = (item['container'] ?? 'mp4').toString().toLowerCase();
            videos.add(MediaOption(
              title: 'فيديو ${ext.toUpperCase()} — ${h}p (Invidious)',
              subtitle: 'صوت وصورة',
              type: 'video',
              url: item['url'].toString(),
              ext: ext,
              height: h,
              fileName: '$baseName [${h}p].$ext',
            ));
          }
        }

        final adaptive = decoded['adaptiveFormats'];
        if (adaptive is List) {
          for (final item in adaptive) {
            if (item is! Map || item['url'] is! String) continue;
            final typeStr = (item['type'] ?? '').toString().toLowerCase();
            if (!typeStr.startsWith('audio/')) continue;
            final ext = typeStr.contains('mp4') ? 'm4a' : 'webm';
            if (!seenA.add(ext)) continue;
            audios.add(MediaOption(
              title: 'صوت فقط ($ext) (Invidious)',
              subtitle: 'رابط صوت مباشر',
              type: 'audio',
              url: item['url'].toString(),
              ext: ext,
              audioFormat: ext,
              fileName: '$baseName.$ext',
            ));
          }
        }

        final images = <MediaOption>[];
        final thumbs = decoded['videoThumbnails'];
        if (thumbs is List && thumbs.isNotEmpty && thumbs.first is Map) {
          final thumbUrl = thumbs.first['url']?.toString();
          if (thumbUrl != null && thumbUrl.startsWith('http')) {
            images.add(MediaOption(
              title: 'تحميل الصورة المصغرة (Original)',
              subtitle: 'Invidious',
              type: 'image',
              url: thumbUrl,
              ext: 'jpg',
              fileName: '$baseName.jpg',
            ));
          }
        }

        final result = ExtractResult(
          title: title,
          videos: videos,
          audios: audios,
          images: images,
        );
        if (videos.isNotEmpty || audios.isNotEmpty) return result;
      } catch (_) {}
    }
    return null;
  }

  static Future<ExtractResult> _youtube(String url) async {
    final yt = YoutubeExplode();
    try {
      final video =
          await yt.videos.get(url).timeout(const Duration(seconds: 12));
      final manifest = await _getManifestRobust(yt, video.id);
      final base = _safeTitle(video.title);

      final videos = <MediaOption>[];
      final seen = <String>{};

      final muxed = manifest.muxed.toList()
        ..sort((a, b) =>
            b.videoResolution.height.compareTo(a.videoResolution.height));
      final muxedHeights = <int>{};
      for (final s in muxed) {
        final h = s.videoResolution.height;
        muxedHeights.add(h);
        if (!seen.add('${h}p')) continue;
        videos.add(MediaOption(
          title: 'فيديو MP4 — ${h}p',
          subtitle: '${_mb(s.size.totalBytes)} • صوت وصورة',
          type: 'video',
          url: s.url.toString(),
          ext: 'mp4',
          height: h,
          fileName: '$base [${h}p].mp4',
          source: s,
        ));
      }

      final audios = <MediaOption>[];
      final audioStreams = manifest.audioOnly.toList()
        ..sort((a, b) =>
            b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
      final seenAudio = <String>{};
      for (final a in audioStreams) {
        final ext = a.container.name == 'mp4' ? 'm4a' : a.container.name;
        if (!seenAudio.add(ext)) continue;
        audios.add(MediaOption(
          title: 'صوت فقط ($ext) — ${a.bitrate.kiloBitsPerSecond.round()} kbps',
          subtitle: _mb(a.size.totalBytes),
          type: 'audio',
          url: a.url.toString(),
          ext: ext,
          audioFormat: ext,
          fileName: '$base.$ext',
          source: a,
        ));
      }

      if (Mp3Converter.supported && audioStreams.isNotEmpty) {
        final m4aList =
            audioStreams.where((a) => a.container.name == 'mp4').toList();
        final bestAudio =
            m4aList.isNotEmpty ? m4aList.first : audioStreams.first;
        audios.insert(
          0,
          MediaOption(
            title: 'صوت MP3 (تحويل تلقائي)',
            subtitle:
                'يُحمَّل بأفضل جودة ثم يُحوَّل • ${_mb(bestAudio.size.totalBytes)} تقريباً',
            type: 'audio',
            url: bestAudio.url.toString(),
            ext: 'mp3',
            audioFormat: 'mp3',
            fileName: '$base.mp3',
            source: bestAudio,
            toMp3: true,
          ),
        );
        audios.insert(
          1,
          MediaOption(
            title: 'صوت OPUS (تحويل صوتي)',
            subtitle:
                'صوت مضغوط عالي الكفاءة • ${_mb(bestAudio.size.totalBytes)} تقريباً',
            type: 'audio',
            url: bestAudio.url.toString(),
            ext: 'opus',
            audioFormat: 'opus',
            fileName: '$base.opus',
            source: bestAudio,
            toMp3: false,
          ),
        );
      }

      if (Platform.isAndroid) {
        final m4aAudio =
            audioStreams.where((a) => a.container.name == 'mp4').toList();
        if (m4aAudio.isNotEmpty) {
          final aud = m4aAudio.first;
          final vOnly = manifest.videoOnly
              .where((v) => v.videoCodec.toLowerCase().startsWith('avc'))
              .toList()
            ..sort((a, b) {
              final c = b.videoResolution.height
                  .compareTo(a.videoResolution.height);
              if (c != 0) return c;
              return b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
            });
          for (final v in vOnly) {
            final h = v.videoResolution.height;
            if (muxedHeights.contains(h)) continue;
            if (!seen.add('${h}p')) continue;
            videos.add(MediaOption(
              title: 'فيديو MP4 — ${h}p (جودة عالية)',
              subtitle:
                  '${_mb(v.size.totalBytes + aud.size.totalBytes)} • دمج الصوت تلقائياً',
              type: 'video',
              url: v.url.toString(),
              ext: 'mp4',
              height: h,
              fileName: '$base [${h}p].mp4',
              source: v,
              mergeAudio: aud,
            ));
          }
        }
      }

      videos.sort((a, b) => b.height.compareTo(a.height));

      final images = <MediaOption>[
        MediaOption(
          title: 'تحميل الصورة المصغرة (Original)',
          subtitle: 'حفظ مباشر إلى مجلد التحميلات',
          type: 'image',
          url: video.thumbnails.highResUrl,
          ext: 'jpg',
          fileName: '$base.jpg',
        ),
      ];

      return ExtractResult(
        title: video.title,
        videos: videos,
        audios: audios,
        images: images,
      );
    } finally {
      yt.close();
    }
  }

  // ------------------------- أدوات عامة -------------------------
  static Future<dynamic> _getJson(String url,
      {Map<String, String>? headers}) async {
    final ua = await RemoteExtractors.desktopUserAgent();
    final res = await http.get(Uri.parse(url), headers: {
      'User-Agent': ua,
      ...?headers,
    }).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) throw Exception('status ${res.statusCode}');
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  static Map? _asMap(dynamic v) => v is Map ? v : null;

  static String _safeDecode(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  static String _nameFromUrl(String url) {
    final seg = Uri.tryParse(url)
            ?.pathSegments
            .where((s) => s.isNotEmpty)
            .toList() ??
        [];
    if (seg.isEmpty) return 'file';
    return _safeDecode(seg.last);
  }

  static String _extOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return 'bin';
    return name.substring(dot + 1).toLowerCase();
  }

  static String _fileKind(String ext) {
    const programs = ['exe', 'msi', 'apk', 'dmg', 'deb', 'appimage'];
    return programs.contains(ext) ? 'برنامج' : 'ملف';
  }

  static String _videoExtFromUrl(String url) {
    final e = _extOf(Uri.tryParse(url)?.path ?? '');
    const ok = ['mp4', 'webm', 'mkv', 'mov', 'm4v'];
    return ok.contains(e) ? e : 'mp4';
  }

  // ------------------------- مزوّدو المواقع -------------------------
  static Future<ExtractResult?> _siteProvider(String url, String lower) async {
    try {
      if (lower.contains('tiktok.com')) return await _tiktok(url);
      if (RegExp(r'https?://(www\.|mobile\.)?(twitter|x)\.com/')
          .hasMatch(lower)) {
        return await _twitter(url);
      }
      if (lower.contains('vimeo.com/')) return await _vimeo(url);
      if (lower.contains('t.me/')) return await _telegram(url);
    } catch (_) {
      await RemoteExtractors.syncFromRemote();
    }
    return null;
  }

  static Future<ExtractResult?> _tiktok(String url) async {
    final apiUrl = await RemoteExtractors.tiktokApiUrl(url);
    final j = await _getJson(apiUrl);
    final root = _asMap(j);
    final d = _asMap(root?['data']);
    if (root == null || d == null || root['code'] != 0) return null;

    String? abs(dynamic v) {
      if (v is! String || v.isEmpty) return null;
      return v.startsWith('/') ? 'https://www.tikwm.com$v' : v;
    }

    int? sz(dynamic v) => v is num ? v.toInt() : null;
    String sub(int? s) =>
        (s != null && s > 0) ? '${_mb(s)} • صوت وصورة' : 'صوت وصورة';

    final hd = abs(d['hdplay']);
    final sd = abs(d['play']);
    final music = abs(d['music']);
    final cover = abs(d['cover']);

    final videos = <MediaOption>[];
    if (hd != null) {
      videos.add(MediaOption(
        title: 'فيديو تيك توك — HD (بدون علامة مائية)',
        subtitle: sub(sz(d['hd_size'])),
        type: 'video',
        url: hd,
        ext: 'mp4',
        height: 720,
      ));
    }
    if (sd != null) {
      videos.add(MediaOption(
        title: 'فيديو تيك توك — عادي (بدون علامة مائية)',
        subtitle: sub(sz(d['size'])),
        type: 'video',
        url: sd,
        ext: 'mp4',
        height: 480,
      ));
    }
    final audios = <MediaOption>[];
    if (music != null) {
      audios.add(MediaOption(
        title: 'صوت تيك توك (mp3)',
        subtitle: 'الموسيقى / الصوت الأصلي',
        type: 'audio',
        url: music,
        ext: 'mp3',
        audioFormat: 'mp3',
      ));
    }
    final images = <MediaOption>[];
    if (cover != null) {
      images.add(MediaOption(
        title: 'تحميل الصورة (Original)',
        subtitle: 'صورة الغلاف',
        type: 'image',
        url: cover,
        ext: 'jpg',
      ));
    }
    return ExtractResult(
      title: d['title']?.toString(),
      videos: videos,
      audios: audios,
      images: images,
    );
  }

  static Future<ExtractResult?> _twitter(String url) async {
    final m = RegExp(r'(?:twitter|x)\.com/([^/]+)/status/(\d+)').firstMatch(url);
    if (m == null) return null;
    final apiUrl =
        await RemoteExtractors.twitterApiUrl(m.group(1)!, m.group(2)!);
    final j = await _getJson(apiUrl);
    final tweet = _asMap(_asMap(j)?['tweet']);
    final media = _asMap(tweet?['media']);
    if (tweet == null || media == null) return null;

    final videos = <MediaOption>[];
    final vlist = media['videos'];
    if (vlist is List) {
      var i = 0;
      for (final v in vlist) {
        final vm = _asMap(v);
        final u = vm?['url'];
        if (vm == null || u is! String) continue;
        i++;
        final h = (vm['height'] is num) ? (vm['height'] as num).toInt() : 0;
        final label = h > 0 ? '${h}p' : 'أفضل جودة';
        videos.add(MediaOption(
          title: vlist.length > 1 ? 'فيديو X ($i) — $label' : 'فيديو X — $label',
          subtitle: 'صوت وصورة',
          type: 'video',
          url: u,
          ext: 'mp4',
          height: h,
        ));
      }
    }
    final images = <MediaOption>[];
    final plist = media['photos'];
    if (plist is List) {
      var i = 0;
      for (final p in plist) {
        final pm = _asMap(p);
        final u = pm?['url'];
        if (u is! String) continue;
        i++;
        images.add(MediaOption(
          title: 'صورة التغريدة ($i)',
          subtitle: 'جودة أصلية',
          type: 'image',
          url: u,
          ext: 'jpg',
        ));
      }
    }
    if (videos.isEmpty && images.isEmpty) return null;
    final text = tweet['text']?.toString() ?? '';
    return ExtractResult(
      title: text.length > 60 ? text.substring(0, 60) : text,
      videos: videos,
      images: images,
    );
  }

  static Future<ExtractResult?> _vimeo(String url) async {
    final m = RegExp(r'vimeo\.com/(?:.*/)?(\d+)').firstMatch(url);
    if (m == null) return null;
    final configUrl = await RemoteExtractors.vimeoConfigUrl(m.group(1)!);
    final j = await _getJson(
      configUrl,
      headers: {'Referer': 'https://vimeo.com/'},
    );
    final root = _asMap(j);
    final files = _asMap(_asMap(root?['request'])?['files']);
    final prog = files?['progressive'];
    if (prog is! List || prog.isEmpty) return null;

    final items = [];
    for (final p in prog) {
      final pm = _asMap(p);
      if (pm != null && pm['url'] is String) items.add(pm);
    }
    items.sort((a, b) {
      final ha = (a['height'] is num) ? (a['height'] as num).toInt() : 0;
      final hb = (b['height'] is num) ? (b['height'] as num).toInt() : 0;
      return hb.compareTo(ha);
    });

    final videos = <MediaOption>[];
    final seen = <String>{};
    for (final it in items) {
      final h = (it['height'] is num) ? (it['height'] as num).toInt() : 0;
      final q = (it['quality'] ?? '${h}p').toString();
      if (!seen.add(q)) continue;
      videos.add(MediaOption(
        title: 'فيديو MP4 — $q',
        subtitle: 'صوت وصورة',
        type: 'video',
        url: it['url'] as String,
        ext: 'mp4',
        height: h,
      ));
    }
    if (videos.isEmpty) return null;

    final vid = _asMap(root?['video']);
    final thumbs = _asMap(vid?['thumbs']);
    final thumb = thumbs?['base']?.toString();
    final images = <MediaOption>[];
    if (thumb != null && thumb.startsWith('http')) {
      images.add(MediaOption(
        title: 'تحميل الصورة (Original)',
        subtitle: 'صورة الغلاف',
        type: 'image',
        url: thumb,
        ext: 'jpg',
      ));
    }
    return ExtractResult(
      title: vid?['title']?.toString(),
      videos: videos,
      images: images,
    );
  }

  static Future<ExtractResult?> _telegram(String url) async {
    final base = url.split('?').first;
    final suffix = await RemoteExtractors.telegramEmbedSuffix();
    final ua = await RemoteExtractors.desktopUserAgent();
    final res = await http.get(
      Uri.parse('$base$suffix'),
      headers: {'User-Agent': ua},
    ).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return null;
    final body = utf8.decode(res.bodyBytes, allowMalformed: true);

    final vm = RegExp(r'<video[^>]+src="([^"]+)"').firstMatch(body);
    final im = RegExp(r"background-image:url\('([^']+)'\)").firstMatch(body);

    final videos = <MediaOption>[];
    if (vm != null) {
      videos.add(MediaOption(
        title: 'فيديو تيليجرام',
        subtitle: 'صوت وصورة',
        type: 'video',
        url: vm.group(1)!.replaceAll('&amp;', '&'),
        ext: 'mp4',
        height: 480,
      ));
    }
    final images = <MediaOption>[];
    if (im != null) {
      images.add(MediaOption(
        title: 'تحميل الصورة (Original)',
        subtitle: 'صورة المنشور',
        type: 'image',
        url: im.group(1)!.replaceAll('&amp;', '&'),
        ext: 'jpg',
      ));
    }
    if (videos.isEmpty && images.isEmpty) return null;
    return ExtractResult(videos: videos, images: images);
  }

  static Future<ExtractResult?> _probe(String url) async {
    try {
      final ua = await RemoteExtractors.desktopUserAgent();
      final res = await http.head(Uri.parse(url), headers: {
        'User-Agent': ua,
      }).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;

      final type = (res.headers['content-type'] ?? '').toLowerCase();
      if (type.isEmpty || type.contains('text/html')) return null;

      var name = _nameFromUrl(url);
      final cd = res.headers['content-disposition'];
      if (cd != null) {
        final m = RegExp(r'filename\*?=(?:UTF-8\x27\x27)?([^;]+)',
                caseSensitive: false)
            .firstMatch(cd);
        if (m != null) {
          final n = _safeDecode(m.group(1)!.replaceAll('"', '').trim());
          if (n.isNotEmpty) name = n;
        }
      }
      final len = int.tryParse(res.headers['content-length'] ?? '');
      final sizeText = (len != null && len > 0) ? _mb(len) : 'حجم غير معروف';
      final ext = _extOf(name);

      if (type.startsWith('video/')) {
        return ExtractResult(videos: [
          MediaOption(
              title: 'فيديو مباشر ($ext)',
              subtitle: sizeText,
              type: 'video',
              url: url,
              ext: ext == 'bin' ? 'mp4' : ext,
              fileName: name)
        ]);
      }
      if (type.startsWith('audio/')) {
        return ExtractResult(audios: [
          MediaOption(
              title: 'ملف صوتي ($ext)',
              subtitle: sizeText,
              type: 'audio',
              url: url,
              ext: ext == 'bin' ? 'mp3' : ext,
              audioFormat: ext == 'bin' ? 'mp3' : ext,
              fileName: name)
        ]);
      }
      if (type.startsWith('image/')) {
        return ExtractResult(images: [
          MediaOption(
              title: 'تحميل الصورة (Original)',
              subtitle: sizeText,
              type: 'image',
              url: url,
              ext: ext == 'bin' ? 'jpg' : ext,
              fileName: name)
        ]);
      }
      return ExtractResult(files: [
        MediaOption(
            title: '${_fileKind(ext)}: $name',
            subtitle: sizeText,
            type: 'file',
            url: url,
            ext: ext,
            fileName: name)
      ]);
    } catch (_) {
      return null;
    }
  }

  static ExtractResult? _direct(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    const video = ['.mp4', '.webm', '.mkv', '.mov'];
    const audio = ['.mp3', '.m4a', '.aac', '.ogg', '.wav'];
    const image = ['.jpg', '.jpeg', '.png', '.webp', '.gif'];
    const fileExts = [
      '.exe', '.msi', '.zip', '.rar', '.7z', '.apk', '.iso', '.pdf',
      '.doc', '.docx', '.xls', '.xlsx', '.ppt', '.pptx', '.dmg', '.deb',
      '.tar', '.gz', '.appimage'
    ];

    String? match(List<String> exts) {
      for (final e in exts) {
        if (path.endsWith(e)) return e.substring(1);
      }
      return null;
    }

    final f = match(fileExts);
    if (f != null) {
      final name = _nameFromUrl(url);
      return ExtractResult(files: [
        MediaOption(
            title: '${_fileKind(f)}: $name',
            subtitle: 'ملف مباشر (${f.toUpperCase()})',
            type: 'file',
            url: url,
            ext: f,
            fileName: name)
      ]);
    }

    final v = match(video);
    if (v != null) {
      return ExtractResult(videos: [
        MediaOption(
            title: 'فيديو مباشر ($v)',
            subtitle: 'ملف مباشر',
            type: 'video',
            url: url,
            ext: v)
      ]);
    }
    final a = match(audio);
    if (a != null) {
      return ExtractResult(audios: [
        MediaOption(
            title: 'ملف صوتي ($a)',
            subtitle: 'ملف مباشر',
            type: 'audio',
            url: url,
            ext: a,
            audioFormat: a)
      ]);
    }
    final i = match(image);
    if (i != null) {
      return ExtractResult(images: [
        MediaOption(
            title: 'تحميل الصورة (Original)',
            subtitle: 'ملف مباشر',
            type: 'image',
            url: url,
            ext: i == 'jpeg' ? 'jpg' : i)
      ]);
    }
    return null;
  }

  static String _unescape(String s) {
    String out;
    try {
      out = jsonDecode('"$s"') as String;
    } catch (_) {
      out = s
          .replaceAll(r'\/', '/')
          .replaceAll(r'\u0025', '%')
          .replaceAll(r'\u0026', '&');
    }
    return out.replaceAll('&amp;', '&');
  }

  static String? _grab(String html, List<String> patterns) {
    for (final p in patterns) {
      final m = RegExp(p).firstMatch(html);
      final g = m?.group(1);
      if (g != null && g.isNotEmpty) return _unescape(g);
    }
    return null;
  }

  static Future<String?> _loadHtml(String url, String ua) async {
    try {
      final res = await http.get(Uri.parse(url), headers: {
        'User-Agent': ua,
        'Accept-Language': 'en-US,en;q=0.9',
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      }).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return utf8.decode(res.bodyBytes, allowMalformed: true);
      }
    } catch (_) {}
    return null;
  }

  static _PageInfo _parseDom(String htmlText, String base) {
    final doc = html_parser.parse(htmlText);

    String? meta(String key) {
      final e = doc.querySelector('meta[property="$key"]') ??
          doc.querySelector('meta[name="$key"]');
      final c = e?.attributes['content']?.trim();
      return (c == null || c.isEmpty) ? null : c;
    }

    final baseUri = Uri.tryParse(base);
    final seen = <String>{};
    final vids = <String>[];

    void add(String? raw) {
      if (raw == null || raw.isEmpty) return;
      var abs = raw;
      try {
        if (baseUri != null) abs = baseUri.resolve(raw).toString();
      } catch (_) {}
      if (!abs.toLowerCase().startsWith('http')) return;
      final path = Uri.tryParse(abs)?.path.toLowerCase() ?? '';
      if (path.endsWith('.m3u8') || path.endsWith('.mpd')) return;
      if (seen.add(abs)) vids.add(abs);
    }

    add(meta('og:video:secure_url'));
    add(meta('og:video:url'));
    add(meta('og:video'));
    add(meta('twitter:player:stream'));
    for (final e in doc.querySelectorAll('video')) {
      add(e.attributes['src']);
    }
    for (final e in doc.querySelectorAll('video source')) {
      add(e.attributes['src']);
    }

    final title = meta('og:title') ?? doc.querySelector('title')?.text.trim();
    return _PageInfo(title, meta('og:image'), vids);
  }

  static Future<ExtractResult> _webPage(String url) async {
    String? hd, sd, thumb, title;
    List<String> others = [];

    final desktopUA = await RemoteExtractors.desktopUserAgent();
    final botUA = await RemoteExtractors.botUserAgent();
    final hdList = await RemoteExtractors.hdPatterns();
    final sdList = await RemoteExtractors.sdPatterns();

    for (final ua in [desktopUA, botUA]) {
      final html = await _loadHtml(url, ua);
      if (html == null) continue;

      hd ??= _grab(html, hdList);
      sd ??= _grab(html, sdList);

      final info = _parseDom(html, url);
      thumb ??= info.thumb;
      title ??= info.title;
      if (others.isEmpty) others = info.videos;

      if (hd != null || sd != null || others.isNotEmpty) break;
    }

    final videos = <MediaOption>[];
    if (hd != null) {
      videos.add(MediaOption(
        title: 'فيديو MP4 — جودة عالية (HD)',
        subtitle: 'صوت وصورة',
        type: 'video',
        url: hd,
        ext: 'mp4',
        height: 720,
      ));
    }
    if (sd != null) {
      videos.add(MediaOption(
        title: 'فيديو MP4 — جودة عادية (SD)',
        subtitle: 'حجم أصغر وتحميل أسرع',
        type: 'video',
        url: sd,
        ext: 'mp4',
        height: 360,
      ));
    }
    if (videos.isEmpty && others.isNotEmpty) {
      final list = others.take(4).toList();
      for (var i = 0; i < list.length; i++) {
        videos.add(MediaOption(
          title: list.length == 1
              ? 'فيديو — أفضل جودة متاحة'
              : 'فيديو — خيار ${i + 1}',
          subtitle: 'صوت وصورة',
          type: 'video',
          url: list[i],
          ext: _videoExtFromUrl(list[i]),
          height: 480,
        ));
      }
    }

    final images = <MediaOption>[];
    if (thumb != null) {
      images.add(MediaOption(
        title: 'تحميل الصورة (Original)',
        subtitle: 'حفظ مباشر إلى مجلد التحميلات',
        type: 'image',
        url: thumb,
        ext: 'jpg',
      ));
    }

    return ExtractResult(title: title, videos: videos, images: images);
  }
}
