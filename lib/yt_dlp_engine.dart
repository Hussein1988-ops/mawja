import 'dart:convert';
import 'package:flutter/services.dart';
import 'extractor_engine.dart';

/// محرك yt-dlp الأصلي (youtubedl-android) — يعمل على أندرويد فقط
class YtDlpEngine {
  static const MethodChannel _ch = MethodChannel('mawja/ytdlp');

  static String _safe(String s) =>
      s.replaceAll(RegExp(r'[\\/:*?"<>|\n\r]'), ' ').trim();

  /// يلصق ترويسات yt-dlp الأصلية (http_headers) كـ fragment بآخر الرابط؛
  /// مُحمِّل Hu92 يقرؤها ويحذفها قبل الطلب (الـ fragment لا يُرسل للسيرفر أصلاً)
  static String _urlOf(Map f) {
    final u = f['url']?.toString() ?? '';
    final hh = f['http_headers'];
    if (u.startsWith('http') && hh is Map && hh.isNotEmpty) {
      final m = <String, String>{};
      hh.forEach((k, v) {
        if (k != null && v != null) m[k.toString()] = v.toString();
      });
      if (m.isNotEmpty) {
        final enc = base64Url.encode(utf8.encode(jsonEncode(m)));
        return '$u#mawja_hh=$enc';
      }
    }
    return u;
  }

  /// نسخة yt-dlp ونتيجة آخر تحديث (للتشخيص بسجل الواجهة)
  static Future<String> info() async {
    try {
      final r = await _ch
          .invokeMethod<String>('info')
          .timeout(const Duration(seconds: 5));
      return r ?? '?';
    } catch (e) {
      return 'info error: $e';
    }
  }

  static Future<ExtractResult?> extractFallback(String url) async {
    final sw = Stopwatch()..start();
    try {
      final raw = await _ch
          .invokeMethod<String>('extract', {'url': url})
          .timeout(const Duration(seconds: 110));
      if (raw == null || raw.trim().isEmpty) return null;
      final start = raw.indexOf('{');
      if (start < 0) return null;
      final data = jsonDecode(raw.substring(start));
      if (data is! Map) return null;

      final title = data['title']?.toString();
      final base = _safe(title ?? 'Mawja');
      final videos = <MediaOption>[];
      final audios = <MediaOption>[];
      final images = <MediaOption>[];
      final seenV = <int>{};
      final seenA = <String>{};

      final formats = data['formats'];
      if (formats is List) {
        final list = formats.whereType<Map>().toList();
        int h(Map f) => (f['height'] is num) ? (f['height'] as num).toInt() : 0;
        double abr(Map f) => (f['abr'] is num) ? (f['abr'] as num).toDouble() : 0;
        list.sort((a, b) => h(b).compareTo(h(a)));

        for (final f in list) {
          final u = _urlOf(f);
          if (!u.startsWith('http')) continue;
          final proto = (f['protocol'] ?? '').toString();
          if (proto.contains('m3u8') || proto.contains('dash')) continue;
          final vc = (f['vcodec'] ?? 'none').toString();
          final ac = (f['acodec'] ?? 'none').toString();
          final ext = (f['ext'] ?? 'mp4').toString();
          if (vc != 'none' && ac != 'none') {
            final hh = h(f);
            if (hh <= 0 || !seenV.add(hh)) continue;
            videos.add(MediaOption(
              title: 'فيديو ${ext.toUpperCase()} — ${hh}p',
              subtitle: 'رابط مباشر (yt-dlp)',
              type: 'video',
              url: u,
              ext: ext,
              height: hh,
              fileName: '$base [${hh}p].$ext',
            ));
          }
        }

        // جودات عالية: فيديو (H.264) بدون صوت + صوت m4a ثم دمج بالخدمة
        final aacList = list.where((f) =>
            (f['vcodec'] ?? 'none').toString() == 'none' &&
            (f['acodec'] ?? '').toString().startsWith('mp4a') &&
            (f['url'] ?? '').toString().startsWith('http') &&
            !(f['protocol'] ?? '').toString().contains('m3u8') &&
            !(f['protocol'] ?? '').toString().contains('dash')).toList();
        aacList.sort((a, b) => abr(b).compareTo(abr(a)));
        int sizeOf(Map f) {
          final v = f['filesize'] ?? f['filesize_approx'];
          return v is num ? v.toInt() : 0;
        }

        if (aacList.isNotEmpty) {
          final bestAudio = aacList.first;
          final stream =
              DirectStream(_urlOf(bestAudio), sizeOf(bestAudio));
          for (final f in list) {
            final u = _urlOf(f);
            if (!u.startsWith('http')) continue;
            final proto = (f['protocol'] ?? '').toString();
            if (proto.contains('m3u8') || proto.contains('dash')) continue;
            if ((f['acodec'] ?? 'none').toString() != 'none') continue;
            if (!(f['vcodec'] ?? '').toString().startsWith('avc')) continue;
            final hh = h(f);
            if (hh <= 0 || !seenV.add(hh)) continue;
            videos.add(MediaOption(
              title: 'فيديو MP4 — ${hh}p',
              subtitle: 'جودة عالية (دمج الصوت تلقائياً)',
              type: 'video',
              url: u,
              ext: 'mp4',
              height: hh,
              fileName: '$base [${hh}p].mp4',
              mergeAudio: stream,
              size: sizeOf(f),
            ));
          }
          videos.sort((a, b) => b.height.compareTo(a.height));
        }

        final aList = list.where((f) =>
            (f['vcodec'] ?? 'none').toString() == 'none' &&
            (f['acodec'] ?? 'none').toString() != 'none').toList();
        aList.sort((a, b) => abr(b).compareTo(abr(a)));
        for (final f in aList) {
          final u = _urlOf(f);
          if (!u.startsWith('http')) continue;
          final proto = (f['protocol'] ?? '').toString();
          if (proto.contains('m3u8') || proto.contains('dash')) continue;
          final ext = (f['ext'] ?? 'm4a').toString();
          if (!seenA.add(ext)) continue;
          final kbps = abr(f).round();
          audios.add(MediaOption(
            title: kbps > 0
                ? 'صوت فقط ($ext) — $kbps kbps'
                : 'صوت فقط ($ext)',
            subtitle: 'رابط صوت مباشر (yt-dlp)',
            type: 'audio',
            url: u,
            ext: ext,
            audioFormat: ext,
            fileName: '$base.$ext',
            size: (f['filesize'] ?? f['filesize_approx']) is num
                ? ((f['filesize'] ?? f['filesize_approx']) as num).toInt()
                : 0,
          ));
        }
      }

      final thumb = data['thumbnail']?.toString();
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

      final res = ExtractResult(
          title: title, videos: videos, audios: audios, images: images);
      return res.isEmpty ? null : res;
    } catch (e) {
      ExtractorEngine.logError('yt-dlp (${sw.elapsed.inSeconds}s): $e');
      return null;
    }
  }
}
