import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

/// خيار تحميل واحد (فيديو / صوت / صورة)
class MediaOption {
  final String title;
  final String subtitle;
  final String type; // video | audio | image
  final String url;
  final String ext;
  final int height;

  const MediaOption({
    required this.title,
    required this.subtitle,
    required this.type,
    required this.url,
    required this.ext,
    this.height = 0,
  });
}

class ExtractResult {
  final String? title;
  final List<MediaOption> videos;
  final List<MediaOption> audios;
  final List<MediaOption> images;

  ExtractResult({
    this.title,
    this.videos = const [],
    this.audios = const [],
    this.images = const [],
  });

  bool get isEmpty => videos.isEmpty && audios.isEmpty && images.isEmpty;
}

/// المحرّك الداخلي: يحلّ مكان السيرفر، يشتغل داخل التطبيق نفسه
class ExtractorEngine {
  static Future<ExtractResult> extract(String url) async {
    final clean = url.trim();
    final lower = clean.toLowerCase();

    if (lower.contains('youtube.com') || lower.contains('youtu.be')) {
      return _youtube(clean);
    }
    final direct = _direct(clean);
    if (direct != null) return direct;
    return _webPage(clean); // فيسبوك + أي صفحة فيها og:video
  }

  static String _mb(int bytes) =>
      '${(bytes / 1048576).toStringAsFixed(1)} MB';

  // ------------------------- يوتيوب (بمكتبة youtube_explode_dart) -------------------------
  static Future<ExtractResult> _youtube(String url) async {
    final yt = YoutubeExplode();
    try {
      final video = await yt.videos.get(url);
      final manifest = await yt.videos.streamsClient.getManifest(video.id);

      final videos = <MediaOption>[];
      final seen = <String>{};
      final muxed = manifest.muxed.toList()
        ..sort((a, b) =>
            b.videoResolution.height.compareTo(a.videoResolution.height));
      for (final s in muxed) {
        final h = s.videoResolution.height;
        if (!seen.add('${h}p')) continue;
        videos.add(MediaOption(
          title: 'فيديو MP4 — ${h}p',
          subtitle: '${_mb(s.size.totalBytes)} • صوت وصورة',
          type: 'video',
          url: s.url.toString(),
          ext: 'mp4',
          height: h,
        ));
      }

      final audios = <MediaOption>[];
      final audioStreams = manifest.audioOnly.toList()
        ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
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
        ));
      }

      final images = <MediaOption>[
        MediaOption(
          title: 'تحميل الصورة المصغرة (Original)',
          subtitle: 'حفظ مباشر إلى مجلد التحميلات',
          type: 'image',
          url: video.thumbnails.highResUrl,
          ext: 'jpg',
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

  // ------------------------- رابط ملف مباشر -------------------------
  static ExtractResult? _direct(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    const video = ['.mp4', '.webm', '.mkv', '.mov'];
    const audio = ['.mp3', '.m4a', '.aac', '.ogg', '.wav'];
    const image = ['.jpg', '.jpeg', '.png', '.webp', '.gif'];

    String? match(List<String> exts) {
      for (final e in exts) {
        if (path.endsWith(e)) return e.substring(1);
      }
      return null;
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
            ext: a)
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

  // ------------------------- فيسبوك وأي صفحة ويب -------------------------
  static const _desktopUA =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
  static const _botUA = 'facebookexternalhit/1.1';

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
      }).timeout(const Duration(seconds: 25));
      if (res.statusCode == 200) {
        return utf8.decode(res.bodyBytes, allowMalformed: true);
      }
    } catch (_) {}
    return null;
  }

  static Future<ExtractResult> _webPage(String url) async {
    String? hd, sd, ogVideo, thumb, title;

    for (final ua in [_desktopUA, _botUA]) {
      final html = await _loadHtml(url, ua);
      if (html == null) continue;

      hd ??= _grab(html, [
        r'"browser_native_hd_url":"([^"]+)"',
        r'"playable_url_quality_hd":"([^"]+)"',
        r'hd_src_no_ratelimit:"([^"]+)"',
        r'hd_src:"([^"]+)"',
      ]);
      sd ??= _grab(html, [
        r'"browser_native_sd_url":"([^"]+)"',
        r'"playable_url":"([^"]+)"',
        r'sd_src_no_ratelimit:"([^"]+)"',
        r'sd_src:"([^"]+)"',
      ]);
      ogVideo ??= _grab(html, [
        r'<meta[^>]+property="og:video:secure_url"[^>]+content="([^"]+)"',
        r'<meta[^>]+property="og:video:url"[^>]+content="([^"]+)"',
        r'<meta[^>]+property="og:video"[^>]+content="([^"]+)"',
      ]);
      thumb ??= _grab(html, [
        r'<meta[^>]+property="og:image"[^>]+content="([^"]+)"',
      ]);
      title ??= _grab(html, [
        r'<meta[^>]+property="og:title"[^>]+content="([^"]+)"',
      ]);

      if (hd != null || sd != null || ogVideo != null) break;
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
    if (videos.isEmpty && ogVideo != null) {
      videos.add(MediaOption(
        title: 'فيديو — أفضل جودة متاحة',
        subtitle: 'صوت وصورة',
        type: 'video',
        url: ogVideo,
        ext: 'mp4',
        height: 480,
      ));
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
