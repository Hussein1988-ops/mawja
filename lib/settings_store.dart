import 'package:shared_preferences/shared_preferences.dart';

/// إعدادات التطبيق (تُحفظ على الجهاز)
class SettingsStore {
  static int mp3Bitrate = 192; // 128 / 192 / 256 / 320
  static String defaultTab = 'video'; // video | audio

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      mp3Bitrate = p.getInt('mp3_bitrate') ?? 192;
      defaultTab = p.getString('default_tab') ?? 'video';
    } catch (_) {}
  }

  static Future<void> setMp3Bitrate(int v) async {
    mp3Bitrate = v;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt('mp3_bitrate', v);
    } catch (_) {}
  }

  static Future<void> setDefaultTab(String v) async {
    defaultTab = v;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('default_tab', v);
    } catch (_) {}
  }
}
