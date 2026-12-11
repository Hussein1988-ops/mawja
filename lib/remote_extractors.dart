import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// يجلب ويحدّث قواعد الاستخراج ومزوّدات المواقع أونلاين من GitHub
/// ويحفظ نسخة محلية ككاش عند انقطاع الاتصال أو بطء الشبكة.
class RemoteExtractors {
  static const String remoteUrl =
      'https://raw.githubusercontent.com/Hussein1988-ops/mawja/main/extractors.json';

  static const String defaultDesktopUA =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  static const String defaultBotUA = 'facebookexternalhit/1.1';

  static const List<String> defaultHdPatterns = [
    r'"browser_native_hd_url":"([^"]+)"',
    r'"playable_url_quality_hd":"([^"]+)"',
    r'hd_src_no_ratelimit:"([^"]+)"',
    r'hd_src:"([^"]+)"',
  ];

  static const List<String> defaultSdPatterns = [
    r'"browser_native_sd_url":"([^"]+)"',
    r'"playable_url":"([^"]+)"',
    r'sd_src_no_ratelimit:"([^"]+)"',
    r'sd_src:"([^"]+)"',
  ];

  static dynamic _cachedConfig;
  static DateTime? _lastSync;

  static Future<File> _cacheFile() async {
    final dir = await getApplicationSupportDirectory();
    final f = File('${dir.path}${Platform.pathSeparator}extractors_cache.json');
    if (!await f.parent.exists()) {
      await f.parent.create(recursive: true);
    }
    return f;
  }

  /// تحميل الإعدادات من الكاش المحلي أولاً ثم تحديثها من GitHub في الخلفية
  static Future<dynamic> getConfig({bool forceRefresh = false}) async {
    if (_cachedConfig != null && !forceRefresh) {
      if (_lastSync == null ||
          DateTime.now().difference(_lastSync!) > const Duration(hours: 6)) {
        syncFromRemote();
      }
      return _cachedConfig;
    }

    try {
      final file = await _cacheFile();
      if (await file.exists()) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _cachedConfig = decoded;
        }
      }
    } catch (_) {}

    if (forceRefresh || _cachedConfig == null) {
      await syncFromRemote();
    } else {
      syncFromRemote();
    }

    return _cachedConfig ?? {};
  }

  /// مزامنة فورية لملف القواعد من GitHub
  static Future<bool> syncFromRemote() async {
    try {
      final res = await http.get(
        Uri.parse(remoteUrl),
        headers: {'User-Agent': defaultDesktopUA},
      ).timeout(const Duration(seconds: 12));

      if (res.statusCode != 200) return false;
      final text = utf8.decode(res.bodyBytes);
      final decoded = jsonDecode(text);
      if (decoded is! Map) return false;

      _cachedConfig = decoded;
      _lastSync = DateTime.now();

      try {
        final file = await _cacheFile();
        await file.writeAsString(text, flush: true);
      } catch (_) {}
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<String> desktopUserAgent() async {
    final cfg = await getConfig();
    final ua = cfg is Map ? cfg['user_agents']?['desktop'] : null;
    if (ua is String && ua.trim().isNotEmpty) return ua.trim();
    return defaultDesktopUA;
  }

  static Future<String> botUserAgent() async {
    final cfg = await getConfig();
    final ua = cfg is Map ? cfg['user_agents']?['bot'] : null;
    if (ua is String && ua.trim().isNotEmpty) return ua.trim();
    return defaultBotUA;
  }

  static Future<String> tiktokApiUrl(String targetUrl) async {
    final cfg = await getConfig();
    final tpl =
        cfg is Map ? cfg['providers']?['tiktok']?['api_template'] : null;
    final template = (tpl is String && tpl.isNotEmpty)
        ? tpl
        : 'https://www.tikwm.com/api/?hd=1&url={url}';
    return template.replaceAll('{url}', Uri.encodeComponent(targetUrl));
  }

  static Future<String> twitterApiUrl(String user, String statusId) async {
    final cfg = await getConfig();
    final tpl =
        cfg is Map ? cfg['providers']?['twitter']?['api_template'] : null;
    final template = (tpl is String && tpl.isNotEmpty)
        ? tpl
        : 'https://api.fxtwitter.com/{user}/status/{id}';
    return template.replaceAll('{user}', user).replaceAll('{id}', statusId);
  }

  static Future<String> vimeoConfigUrl(String videoId) async {
    final cfg = await getConfig();
    final tpl =
        cfg is Map ? cfg['providers']?['vimeo']?['config_template'] : null;
    final template = (tpl is String && tpl.isNotEmpty)
        ? tpl
        : 'https://player.vimeo.com/video/{id}/config';
    return template.replaceAll('{id}', videoId);
  }

  static Future<String> telegramEmbedSuffix() async {
    final cfg = await getConfig();
    final sfx =
        cfg is Map ? cfg['providers']?['telegram']?['embed_suffix'] : null;
    if (sfx is String && sfx.isNotEmpty) return sfx;
    return '?embed=1&mode=tme';
  }

  static Future<String> youtubeOembedUrl(String targetUrl) async {
    final cfg = await getConfig();
    final tpl = cfg is Map
        ? cfg['fallback_instances']?['youtube_oembed']
        : null;
    final template = (tpl is String && tpl.isNotEmpty)
        ? tpl
        : 'https://www.youtube.com/oembed?url={url}&format=json';
    return template.replaceAll('{url}', Uri.encodeComponent(targetUrl));
  }

  static Future<List<String>> hdPatterns() async {
    final cfg = await getConfig();
    final list = cfg is Map ? cfg['web_page_rules']?['hd_patterns'] : null;
    if (list is List && list.isNotEmpty) {
      return list.map((e) => e.toString()).toList();
    }
    return defaultHdPatterns;
  }

  static Future<List<String>> sdPatterns() async {
    final cfg = await getConfig();
    final list = cfg is Map ? cfg['web_page_rules']?['sd_patterns'] : null;
    if (list is List && list.isNotEmpty) {
      return list.map((e) => e.toString()).toList();
    }
    return defaultSdPatterns;
  }
}
