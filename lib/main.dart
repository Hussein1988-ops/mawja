import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'download_core.dart';
import 'download_sheet.dart';
import 'download_worker.dart';
import 'engine_panel.dart';
import 'downloads_panel.dart';
import 'hu92_dl.dart';
import 'settings_store.dart';
import 'share_app.dart';
import 'splash_screen.dart';
import 'ui_kit.dart';

void main() {
  runApp(const MawjaApp());
}

/// نقطة دخول لوحة المشاركة السريعة (تُستدعى من ShareActivity في الأندرويد)
@pragma('vm:entry-point')
void shareMain() {
  runApp(const ShareApp());
}

/// نقطة دخول خدمة التحميل بالخلفية (تُستدعى من DownloadService في الأندرويد)
@pragma('vm:entry-point')
void downloadMain() {
  WidgetsFlutterBinding.ensureInitialized();
  // محرك الخدمة لا يسجّل الإضافات تلقائياً: نفعّل تسجيل إضافات Dart هنا
  DartPluginRegistrant.ensureInitialized();
  // أي خطأ غير ممسوك داخل الخدمة يُسجَّل بدل أن يختفي بصمت
  runZonedGuarded(() {
    DownloadWorker.start();
  }, (e, st) {
    Hu92Log.write('/storage/emulated/0/Download/Mawja', 'worker zone', e, st);
  });
}

class MawjaApp extends StatelessWidget {
  const MawjaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'موجة | Mawja',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: kBg,
        primaryColor: kCyan,
        colorScheme: const ColorScheme.dark(
          primary: kCyan,
          secondary: kBlue,
          surface: kCard,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: kBg,
          elevation: 0,
        ),
      ),
      // الاتجاه من اليمين لليسار لكل الشاشات والنوافذ
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const SplashScreen(next: HomeScreen()),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final TextEditingController _urlController = TextEditingController();
  final FocusNode _focus = FocusNode();
  String _appVersion = '1.0.0';
  bool _isCheckingUpdate = false;
  StreamSubscription? _intentSub;

  final String _githubVersionUrl =
      'https://raw.githubusercontent.com/Hussein1988-ops/mawja/main/version.json';
  final String _releasesPage =
      'https://github.com/Hussein1988-ops/mawja/releases/latest';

  bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(() {
      if (mounted) setState(() {});
    });
    _loadAppVersion();
    _initSharingListener();
    _askNotificationPermission();
    SettingsStore.load();
    BackgroundDownloads.init();
    DownloadsStore.syncFromPrefs();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // عند العودة للتطبيق: نحدّث قائمة التحميلات (قد تكون اكتملت بالخلفية)
    if (state == AppLifecycleState.resumed) {
      SettingsStore.load();
      DownloadsStore.syncFromPrefs();
    }
  }

  /// إذن الإشعارات (أندرويد 13+) لإظهار تقدم التحميل بالخلفية
  Future<void> _askNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      final st = await Permission.notification.status;
      if (st.isDenied) await Permission.notification.request();
    } catch (_) {}
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _appVersion = info.version;
        });
      }
    } catch (_) {}
  }

  void _initSharingListener() {
    // استقبال "مشاركة" داخل الشاشة الرئيسية (احتياط). المشاركة العادية تذهب للوحة الشفافة.
    if (!_isMobile) return;
    try {
      ReceiveSharingIntent.instance.getInitialMedia().then((value) {
        if (value.isNotEmpty && value.first.path.isNotEmpty) {
          _openDownloadSheet(value.first.path);
        }
        ReceiveSharingIntent.instance.reset();
      });

      _intentSub =
          ReceiveSharingIntent.instance.getMediaStream().listen((value) {
        if (value.isNotEmpty && value.first.path.isNotEmpty) {
          _openDownloadSheet(value.first.path);
        }
      });
    } catch (_) {}
  }

  void _openDownloadSheet(String rawInput) {
    final cleanInput = rawInput.trim();
    if (cleanInput.isEmpty) {
      _showSnackBar('⚠️ يرجى مشاركة رابط أو لصقه أولاً.');
      return;
    }

    final urlMatch = RegExp(r'(https?://[^\s]+)').firstMatch(cleanInput);
    final extractedUrl = urlMatch != null ? urlMatch.group(0)! : cleanInput;

    _urlController.text = extractedUrl;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 680),
      builder: (_) => DownloadOptionsSheet(
        url: extractedUrl,
        onDownloadStarted: (title, type, quality, savedPath) {
          _showSnackBar(Platform.isAndroid
              ? '⬇️ بدأ التحميل بالخلفية — تابعه من قسم "جارية" أو من الإشعارات'
              : '✅ تم الحفظ في: ${File(savedPath).parent.path}');
        },
      ),
    );
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      _showSnackBar('⚠️ الحافظة فارغة.');
      return;
    }
    setState(() => _urlController.text = text);
  }

  bool _isNewer(String a, String b) {
    List<int> parse(String v) => v
        .split('+')
        .first
        .split('.')
        .map((e) => int.tryParse(e.trim()) ?? 0)
        .toList();
    final x = parse(a);
    final y = parse(b);
    for (int i = 0; i < 3; i++) {
      final xi = i < x.length ? x[i] : 0;
      final yi = i < y.length ? y[i] : 0;
      if (xi != yi) return xi > yi;
    }
    return false;
  }

  Future<void> _openUrl(String url) async {
    try {
      if (Platform.isWindows) {
        await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
      } else if (Platform.isMacOS) {
        await Process.run('open', [url]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [url]);
      }
    } catch (_) {
      _showSnackBar('تعذر فتح الرابط: $url');
    }
  }

  Future<void> _checkForUpdates() async {
    if (mounted) setState(() => _isCheckingUpdate = true);
    // 1) تحديث محرك التحميل (yt-dlp) داخلياً — يُفعَّل فوراً بدون تثبيت
    String engineMsg = '';
    if (Platform.isAndroid) {
      final r = await updateEngineNow();
      engineMsg = '${r['text']}\n';
    }
    // 2) فحص تحديث التطبيق نفسه (ينزّل الـAPK ويفتح التثبيت)
    try {
      final response = await http.get(Uri.parse(_githubVersionUrl));
      if (response.statusCode == 200) {
        final data = json.decode(utf8.decode(response.bodyBytes));
        final String latestVersion = data['version'].toString().trim();
        final String releaseNotes =
            data['notes']?.toString() ?? 'تحسينات في سرعة التحميل ودعم المنصات.';

        if (_isNewer(latestVersion, _appVersion)) {
          if (!mounted) return;
          if (engineMsg.isNotEmpty) _showSnackBar(engineMsg.trim());
          if (Platform.isAndroid) {
            final String apkUrl = data['apk_url'].toString().trim();
            _showUpdateDialog(latestVersion, apkUrl, releaseNotes);
          } else {
            final String winUrl =
                (data['windows_url'] ?? _releasesPage).toString().trim();
            _showDesktopUpdateDialog(latestVersion, winUrl, releaseNotes);
          }
        } else {
          _showSnackBar('$engineMsg✅ أنت تستخدم أحدث إصدار من تطبيق موجة ($_appVersion)');
        }
      } else {
        _showSnackBar('⚠️ تعذر الوصول إلى ملف التحديث على GitHub.');
      }
    } catch (e) {
      _showSnackBar('❌ تأكد من اتصالك بالإنترنت أو صحة رابط المستودع.');
    } finally {
      if (mounted) setState(() => _isCheckingUpdate = false);
    }
  }

  void _showDesktopUpdateDialog(String newVersion, String url, String notes) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            const Icon(AppIcons.sparkles, color: kCyan),
            const SizedBox(width: 10),
            Text('تحديث جديد ($newVersion)',
                style: const TextStyle(fontSize: 18)),
          ],
        ),
        content: Text(notes,
            style: const TextStyle(color: Colors.white70, fontSize: 14)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('لاحقاً', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: kCyan,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(AppIcons.download, size: 18),
            label: const Text('تحميل التحديث',
                style: TextStyle(fontWeight: FontWeight.bold)),
            onPressed: () {
              Navigator.pop(context);
              _openUrl(url);
            },
          ),
        ],
      ),
    );
  }

  void _showUpdateDialog(String newVersion, String apkUrl, String notes) {
    double downloadProgress = 0.0;
    bool isDownloading = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return Directionality(
              textDirection: TextDirection.rtl,
              child: AlertDialog(
                backgroundColor: const Color(0xFF151C2C),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                title: Row(
                  children: [
                    const Icon(AppIcons.sparkles, color: Color(0xFF00D2FF)),
                    const SizedBox(width: 10),
                    Text('تحديث جديد ($newVersion)', style: const TextStyle(fontSize: 18)),
                  ],
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(notes, style: const TextStyle(color: Colors.white70, fontSize: 14)),
                    const SizedBox(height: 16),
                    if (isDownloading) ...[
                      LinearProgressIndicator(
                        value: downloadProgress > 0 ? downloadProgress : null,
                        backgroundColor: Colors.white12,
                        color: const Color(0xFF00D2FF),
                      ),
                      const SizedBox(height: 8),
                      Center(
                        child: Text(
                          'جاري تحميل التحديث: ${(downloadProgress * 100).toStringAsFixed(0)}%',
                          style: const TextStyle(fontSize: 13, color: Color(0xFF00D2FF)),
                        ),
                      ),
                    ],
                  ],
                ),
                actions: [
                  if (!isDownloading)
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('لاحقاً', style: TextStyle(color: Colors.grey)),
                    ),
                  if (!isDownloading)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00D2FF),
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(AppIcons.download, size: 18),
                      label: const Text('تحديث الآن', style: TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: () async {
                        setDialogState(() => isDownloading = true);
                        try {
                          final dir = await getTemporaryDirectory();
                          final savePath = '${dir.path}/mawja_update_$newVersion.apk';
                          await Dio().download(
                            apkUrl,
                            savePath,
                            onReceiveProgress: (received, total) {
                              if (total > 0) {
                                setDialogState(() {
                                  downloadProgress = received / total;
                                });
                              }
                            },
                          );
                          if (context.mounted) Navigator.pop(context);
                          await OpenFilex.open(savePath);
                        } catch (e) {
                          setDialogState(() => isDownloading = false);
                          _showSnackBar('❌ فشل تحميل ملف التحديث.');
                        }
                      },
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, textDirection: TextDirection.rtl),
        backgroundColor: const Color(0xFF1E293B),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _intentSub?.cancel();
    _urlController.dispose();
    _focus.dispose();
    super.dispose();
  }

  Widget _buildInput() {
    final bool focused = _focus.hasFocus;
    return FadeSlideIn(
      index: 1,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: focused
              ? const [
                  BoxShadow(
                    color: Color.fromRGBO(0, 210, 255, 0.35),
                    blurRadius: 16,
                    spreadRadius: 1,
                  ),
                ]
              : const [],
        ),
        child: TextField(
          controller: _urlController,
          focusNode: _focus,
          textInputAction: TextInputAction.go,
          onSubmitted: _openDownloadSheet,
          decoration: InputDecoration(
            hintText: 'الصق رابط فيديو / صوت / صورة / ملف أو برنامج هنا...',
            hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
            filled: true,
            fillColor: kCard,
            prefixIcon: const Icon(AppIcons.link, color: kCyan),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'لصق',
                  icon: const Icon(Icons.content_paste_rounded,
                      color: Colors.white54, size: 20),
                  onPressed: _pasteFromClipboard,
                ),
                IconButton(
                  tooltip: 'ابدأ',
                  icon: const Icon(AppIcons.arrowLeftCircle, color: kCyan),
                  onPressed: () => _openDownloadSheet(_urlController.text),
                ),
              ],
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFooter() {
    return const FadeSlideIn(
      index: 3,
      child: Padding(
        padding: EdgeInsets.only(top: 4),
        child: Text(
          'تم التطوير بواسطة حسين عبد المجيد  •  © 2026 amulie92',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white38, fontSize: 11),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 68,
        title: Row(
          children: [
            const MawjaLogo(size: 42),
            const SizedBox(width: 12),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'موجة | Mawja',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 19),
                ),
                Text(
                  'التحميل الذكي السريع',
                  style: TextStyle(fontSize: 11, color: Colors.white60),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (Platform.isAndroid)
            IconButton(
              tooltip: 'إنستغرام وإعدادات المحرك',
              onPressed: () => showEngineSheet(context),
              icon: const Icon(Icons.tune_rounded, size: 22, color: kCyan),
            ),
          IconButton(
            tooltip: 'تحديث التطبيق والمحرك',
            onPressed: _isCheckingUpdate ? null : _checkForUpdates,
            icon: _isCheckingUpdate
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child:
                        CircularProgressIndicator(strokeWidth: 2, color: kCyan),
                  )
                : const Icon(AppIcons.refreshCw, size: 20, color: kCyan),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: WavesBackground()),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: const EdgeInsets.all(18.0),
                child: Column(
                  children: [
                    _buildInput(),
                    const SizedBox(height: 14),
                    Expanded(child: DownloadsPanel(onMessage: _showSnackBar)),
                    const SizedBox(height: 10),
                    _buildFooter(),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
