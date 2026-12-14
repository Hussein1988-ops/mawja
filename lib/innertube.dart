import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// ستريم واحد من يوتيوب (رابط مباشر جاهز للتحميل)
class YtStream {
  final int itag;
  final String url;
  final String mime; // video/mp4 | audio/mp4 | audio/webm ...
  final String codecs; // avc1.640028 / mp4a.40.2 / opus ...
  final int width;
  final int height;
  final int bitrate;
  final int size; // بالبايت (0 = غير معروف)
  final bool hasVideo;
  final bool hasAudio;
  final String ua; // User-Agent المطلوب عند تحميل هذا الرابط

  const YtStream({
    required this.itag,
    required this.url,
    required this.mime,
    required this.codecs,
    required this.width,
    required this.height,
    required this.bitrate,
    required this.size,
    required this.hasVideo,
    required this.hasAudio,
    required this.ua,
  });

  bool get isMp4 => mime.contains('mp4');
  bool get isWebm => mime.contains('webm');
}

class YtInfo {
  final String title;
  final String? thumbnail;
  final List<YtStream> streams;
  const YtInfo(this.title, this.thumbnail, this.streams);
}

class _Client {
  final String name;
  final String version;
  final int id;
  final String ua;
  final Map<String, dynamic> extra;
  const _Client(this.name, this.version, this.id, this.ua, this.extra);
}

/// اتصال مباشر بواجهة InnerTube الخاصة بيوتيوب عبر عملاء أندرويد
/// (لا يحتاج مكتبة، ولا JavaScript، ولا PO token لهذه العملاء حالياً).
class InnerTube {
  static const List<_Client> _clients = [
    _Client(
      'ANDROID_VR',
      '1.65.10',
      28,
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
      {
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
        'androidSdkVersion': 32,
        'osName': 'Android',
        'osVersion': '12L',
      },
    ),
    _Client(
      'ANDROID',
      '20.10.38',
      3,
      'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
      {
        'osName': 'Android',
        'osVersion': '11',
      },
    ),
  ];

  /// يجلب الصيغ من أكثر من عميل ويدمجها (لأن بعضها يعطي مدمج وبعضها منفصل)
  static Future<YtInfo?> fetch(String videoId) async {
    String? title;
    String? thumb;
    final streams = <YtStream>[];
    final seen = <int>{};
    String? firstError;

    for (final c in _clients) {
      try {
        final info =
            await _fetchWith(c, videoId).timeout(const Duration(seconds: 12));
        if (info == null) continue;
        title ??= info.title;
        thumb ??= info.thumbnail;
        for (final s in info.streams) {
          if (seen.add(s.itag)) streams.add(s);
        }
        final hasMuxed = streams.any((s) => s.hasVideo && s.hasAudio);
        final hasAdaptive = streams.any((s) => s.hasVideo && !s.hasAudio);
        if (hasMuxed && hasAdaptive) break;
      } catch (e) {
        firstError ??= e.toString().replaceFirst('Exception: ', '');
      }
    }

    if (streams.isEmpty) {
      if (firstError != null) throw Exception(firstError);
      return null;
    }
    return YtInfo(title ?? 'Mawja', thumb, streams);
  }

  static Future<YtInfo?> _fetchWith(_Client c, String videoId) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await http.postUrl(Uri.parse(
          'https://www.youtube.com/youtubei/v1/player?prettyPrint=false'));
      req.headers.set(
          HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set(HttpHeaders.userAgentHeader, c.ua);
      req.headers.set('X-YouTube-Client-Name', '${c.id}');
      req.headers.set('X-YouTube-Client-Version', c.version);
      req.headers.set('Origin', 'https://www.youtube.com');
      req.headers.set(HttpHeaders.acceptLanguageHeader, 'en-US,en;q=0.9');

      final body = utf8.encode(jsonEncode({
        'context': {
          'client': {
            'clientName': c.name,
            'clientVersion': c.version,
            'userAgent': c.ua,
            'hl': 'en',
            'gl': 'US',
            'timeZone': 'UTC',
            'utcOffsetMinutes': 0,
            ...c.extra,
          },
        },
        'videoId': videoId,
        'contentCheckOk': true,
        'racyCheckOk': true,
        'playbackContext': {
          'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
        },
      }));
      req.contentLength = body.length;
      req.add(body);

      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        throw Exception('يوتيوب رد بالخطأ HTTP ${resp.statusCode}');
      }
      final j = jsonDecode(text);
      if (j is! Map) return null;

      final ps = j['playabilityStatus'];
      final status = ps is Map ? ps['status']?.toString() : null;
      if (status != 'OK') {
        final reason =
            (ps is Map ? (ps['reason'] ?? ps['status']) : 'غير معروف')
                .toString();
        throw Exception(reason);
      }

      final details = j['videoDetails'];
      final title =
          (details is Map ? details['title'] : null)?.toString() ?? 'Mawja';
      String? thumb;
      if (details is Map && details['thumbnail'] is Map) {
        final list = (details['thumbnail'] as Map)['thumbnails'];
        if (list is List && list.isNotEmpty && list.last is Map) {
          thumb = (list.last as Map)['url']?.toString();
        }
      }

      final sd = j['streamingData'];
      if (sd is! Map) return YtInfo(title, thumb, const []);
      final all = <dynamic>[
        ...((sd['formats'] is List) ? sd['formats'] as List : const []),
        ...((sd['adaptiveFormats'] is List)
            ? sd['adaptiveFormats'] as List
            : const []),
      ];

      final out = <YtStream>[];
      for (final f in all) {
        if (f is! Map) continue;
        final url = f['url'];
        if (url is! String || url.isEmpty) continue; // الروابط المشفّرة نتجاهلها
        if (f['isDrc'] == true) continue;
        final at = f['audioTrack'];
        if (at is Map && at['audioIsDefault'] == false) continue;

        final mimeFull = (f['mimeType'] ?? '').toString();
        final mime = mimeFull.split(';').first.trim();
        final cm = RegExp(r'codecs="([^"]+)"').firstMatch(mimeFull);
        final codecs = cm?.group(1) ?? '';
        final isVideo = mime.startsWith('video/');
        final isAudio = mime.startsWith('audio/');
        if (!isVideo && !isAudio) continue;
        final codecCount = codecs.isEmpty ? 1 : codecs.split(',').length;

        out.add(YtStream(
          itag: (f['itag'] as num?)?.toInt() ?? 0,
          url: '$url#mawja_ua=${Uri.encodeComponent(c.ua)}',
          mime: mime,
          codecs: codecs,
          width: (f['width'] as num?)?.toInt() ?? 0,
          height: (f['height'] as num?)?.toInt() ?? 0,
          bitrate: (f['bitrate'] as num?)?.toInt() ?? 0,
          size: int.tryParse((f['contentLength'] ?? '').toString()) ?? 0,
          hasVideo: isVideo,
          hasAudio: isAudio || (isVideo && codecCount > 1),
          ua: c.ua,
        ));
      }
      return YtInfo(title, thumb, out);
    } finally {
      http.close(force: true);
    }
  }
}
