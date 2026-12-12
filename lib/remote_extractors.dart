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

  static const List<String> defaultPipedInstances = [
    'https://pipedapi.kavin.rocks',
    'https://api.piped.private.coffee',
  ];

  static const List<String> defaultInvidiousInstances = [
    'https://inv.nadeko.net',
    'https://yewtu.be',
  ];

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

  static dynamic _mapAt(dynamic obj, String key) {
    if (obj is Map) {
      return obj[key];
    }
    return null;
  }

  static String _stringOrDefault(dynamic val, String fallback) {
    if (val is String && val.trim().isNotEmpty) {
      return val.trim();
    }
    return fallback;
  }

  static List<String> _stringListOrDefault(dynamic val, List<String> fallback) {
    if (val is List) {
      final out = <String>[];
      for (final item in val) {
        if (item != null) {
          final s = item.toString().trim();
          if (s.isNotEmpty) out.add(s);
        }
      }
      if (out.isNotEmpty) return out;
    }
    return fallback;
  }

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
    final uaSection = _mapAt(cfg, 'user_agents');
    return _stringOrDefault(_mapAt(uaSection, 'desktop'), defaultDesktopUA);
  }

  static Future<String> botUserAgent() async {
    final cfg = await getConfig();
    final uaSection = _mapAt(cfg, 'user_agents');
    return _stringOrDefault(_mapAt(uaSection, 'bot'), defaultBotUA);
  }

  static Future<List<String>> youtubePipedInstances() async {
    final cfg = await getConfig();
    final providers = _mapAt(cfg, 'providers');
    return _stringListOrDefault(
      _mapAt(providers, 'youtube_piped_instances'),
      defaultPipedInstances,
    );
  }

  static Future<List<String>> youtubeInvidiousInstances() async {
    final cfg = await getConfig();
    final providers = _mapAt(cfg, 'providers');
    return _stringListOrDefault(
      _mapAt(providers, 'youtube_invidious_instances'),
      defaultInvidiousInstances,
    );
  }

  static Future<String> tiktokApiUrl(String targetUrl) async {
    final cfg = await getConfig();
    final providers = _mapAt(cfg, 'providers');
    final tiktok = _mapAt(providers, 'tiktok');
    final tpl = _stringOrDefault(
      _mapAt(tiktok, 'api_template'),
      'https://www.tikwm.com/api/?hd=1&url={url}',
    );
    return tpl.replaceAll('{url}', Uri.encodeComponent(targetUrl));
  }

  static Future<String> twitterApiUrl(String user, String statusId) async {
    final cfg = await getConfig();
    final providers = _mapAt(cfg, 'providers');
    final twitter = _mapAt(providers, 'twitter');
    final tpl = _stringOrDefault(
      _mapAt(twitter, 'api_template'),
      'https://api.fxtwitter.com/{user}/status/{id}',
    );
    return tpl.replaceAll('{user}', user).replaceAll('{id}', statusId);
  }

  static Future<String> vimeoConfigUrl(String videoId) async {
    final cfg = await getConfig();
    final providers = _mapAt(cfg, 'providers');
    final vimeo = _mapAt(providers, 'vimeo');
    final tpl = _stringOrDefault(
      _mapAt(vimeo, 'config_template'),
      'https://player.vimeo.com/video/{id}/config',
    );
    return tpl.replaceAll('{id}', videoId);
  }

  static Future<String> telegramEmbedSuffix() async {
    final cfg = await getConfig();
    final providers = _mapAt(cfg, 'providers');
    final telegram = _mapAt(providers, 'telegram');
    return _stringOrDefault(
      _mapAt(telegram, 'embed_suffix'),
      '?embed=1&mode=tme',
    );
  }

  static Future<String> youtubeOembedUrl(String targetUrl) async {
    final cfg = await getConfig();
    final fallbacks = _mapAt(cfg, 'fallback_instances');
    final tpl = _stringOrDefault(
      _mapAt(fallbacks, 'youtube_oembed'),
      'https://www.youtube.com/oembed?url={url}&format=json',
    );
    return tpl.replaceAll('{url}', Uri.encodeComponent(targetUrl));
  }

  static Future<List<String>> hdPatterns() async {
    final cfg = await getConfig();
    final rules = _mapAt(cfg, 'web_page_rules');
    final list = _mapAt(rules, 'hd_patterns');
    if (list is List && list.isNotEmpty) {
      return list.map((e) => e.toString()).toList();
    }
    return defaultHdPatterns;
  }

  static Future<List<String>> sdPatterns() async {
    final cfg = await getConfig();
    final rules = _mapAt(cfg, 'web_page_rules');
    final list = _mapAt(rules, 'sd_patterns');
    if (list is List && list.isNotEmpty) {
      return list.map((e) => e.toString()).toList();
    }
    return defaultSdPatterns;
  }
}
