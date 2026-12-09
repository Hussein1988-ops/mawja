import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'download_sheet.dart';
import 'settings_store.dart';
import 'ui_kit.dart';

/// تطبيق صغير شفاف يعمل داخل ShareActivity:
/// يستقبل الرابط من "مشاركة" ويعرض لوحة التحميل فوق التطبيق السابق.
class ShareApp extends StatelessWidget {
  const ShareApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        canvasColor: Colors.transparent,
        colorScheme: const ColorScheme.dark(
          primary: kCyan,
          secondary: kBlue,
          surface: kCard,
        ),
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const _ShareHome(),
    );
  }
}

class _ShareHome extends StatefulWidget {
  const _ShareHome();

  @override
  State<_ShareHome> createState() => _ShareHomeState();
}

class _ShareHomeState extends State<_ShareHome> {
  static const MethodChannel _ch = MethodChannel('mawja/share');
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _toast(String msg) async {
    try {
      await _ch.invokeMethod('toast', msg);
    } catch (_) {}
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    SystemNavigator.pop(); // يغلق الشاشة الشفافة ويرجع للتطبيق السابق
  }

  Future<void> _start() async {
    String? text;
    try {
      text = await _ch.invokeMethod<String>('getSharedText');
    } catch (_) {}

    final match = RegExp(r'https?://[^\s]+').firstMatch(text ?? '');
    final url = match?.group(0);

    if (url == null) {
      await _toast('⚠️ لم أجد رابطاً في المشاركة');
      _close();
      return;
    }
    await SettingsStore.load();

    // طلب إذن الإشعارات (أندرويد 13+) لإظهار تقدم التحميل بالخلفية
    try {
      final st = await Permission.notification.status;
      if (st.isDenied) await Permission.notification.request();
    } catch (_) {}
    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black38,
      constraints: const BoxConstraints(maxWidth: 680),
      builder: (_) => DownloadOptionsSheet(
        url: url,
        compact: true,
        onDownloadStarted: (title, type, quality, savedPath) {
          _toast('⬇️ بدأ التحميل بالخلفية — تابعه من الإشعارات');
        },
      ),
    );

    _close();
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Colors.transparent,
      body: SizedBox.expand(),
    );
  }
}
