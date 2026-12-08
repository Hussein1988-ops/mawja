import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'download_sheet.dart';
import 'share_app.dart';
import 'download_core.dart';
import 'download_worker.dart';
import 'package:permission_handler/permission_handler.dart';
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
  DownloadWorker.start();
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

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _urlController = TextEditingController();
  final FocusNode _focus = FocusNode();
  String _appVersion = '1.0.0';
  bool _isCheckingUpdate = false;
  StreamSubscription? _intentSub;
  final List<Map<String, String>> _downloadsHistory = [];

  final String _githubVersionUrl =
      'https://raw.githubusercontent.com/Hussein1988-ops/mawja/main/version.json';
  final String _releasesPage =
      'https://github.com/Hussein1988-ops/mawja/releases/latest';

  bool get _isMobile => Platform.isAndroid || Platform.isIOS;
  bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (mounted) setState(() {});
    });
    _loadAppVersion();
    _initSharingListener();
    _askNotificationPermission();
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
    // استقبال "مشاركة" متاح على الموبايل فقط (ليس على ويندوز)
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
          setState(() {
            _downloadsHistory.insert(0, {
              'title': title,
              'type': type,
              'quality': quality,
              'path': savedPath,
            });
          });
          _showSnackBar(Platform.isAndroid
              ? '⬇️ بدأ التحميل بالخلفية — تابعه من الإشعارات'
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

  Future<void> _showInFolder(String path) async {
    try {
      if (Platform.isWindows) {
        await Process.run('explorer.exe', ['/select,$path']);
      } else if (Platform.isMacOS) {
        await Process.run('open', ['-R', path]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [File(path).parent.path]);
      }
    } catch (_) {
      _showSnackBar('تعذر فتح المجلد.');
    }
  }

  Future<void> _checkForUpdates() async {
    setState(() => _isCheckingUpdate = true);
    try {
      final response = await http.get(Uri.parse(_githubVersionUrl));
      if (response.statusCode == 200) {
        final data = json.decode(utf8.decode(response.bodyBytes));
        final String latestVersion = data['version'].toString().trim();
        final String releaseNotes =
            data['notes']?.toString() ?? 'تحسينات في سرعة التحميل ودعم المنصات.';

        if (_isNewer(latestVersion, _appVersion)) {
          if (!mounted) return;
          if (Platform.isAndroid) {
            final String apkUrl = data['apk_url'].toString().trim();
            _showUpdateDialog(latestVersion, apkUrl, releaseNotes);
          } else {
            final String winUrl =
                (data['windows_url'] ?? _releasesPage).toString().trim();
            _showDesktopUpdateDialog(latestVersion, winUrl, releaseNotes);
          }
        } else {
          _showSnackBar('✅ أنت تستخدم أحدث إصدار من تطبيق موجة ($_appVersion)');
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
            const Icon(LucideIcons.sparkles, color: kCyan),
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
            icon: const Icon(LucideIcons.download, size: 18),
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
                    const Icon(LucideIcons.sparkles, color: Color(0xFF00D2FF)),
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
                      icon: const Icon(LucideIcons.download, size: 18),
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

  IconData _iconForType(String? type) {
    switch (type) {
      case 'audio':
        return LucideIcons.music;
      case 'image':
        return LucideIcons.image;
      case 'file':
        return Icons.insert_drive_file_rounded;
      default:
        return LucideIcons.video;
    }
  }

  @override
  void dispose() {
    _intentSub?.cancel();
    _urlController.dispose();
    _focus.dispose();
    super.dispose();
  }

  Widget _chip(String label, IconData icon, int i) {
    return FadeSlideIn(
      index: i,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: kCyan),
            const SizedBox(width: 6),
            Text(label,
                style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
          ],
        ),
      ),
    );
  }

  Widget _buildTipCard() {
    final String tip = _isMobile
        ? 'اضغط "مشاركة" من يوتيوب أو فيسبوك أو أي تطبيق واختر (موجة) لتظهر لك خيارات الفيديو والصوت والصور فوراً!'
        : 'الصق رابط الفيديو أو الملف أو البرنامج في الخانة بالأسفل ثم اضغط السهم لتظهر لك خيارات التحميل.';

    return FadeSlideIn(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              const Color.fromRGBO(0, 210, 255, 0.15),
              const Color.fromRGBO(58, 123, 213, 0.05),
            ],
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color.fromRGBO(0, 210, 255, 0.3)),
        ),
        child: Row(
          children: [
            PulseWidget(
              child: Icon(
                _isMobile ? LucideIcons.share2 : LucideIcons.link,
                color: kCyan,
                size: 30,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                tip,
                style: const TextStyle(
                    fontSize: 13, height: 1.5, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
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
              ? [
                  const BoxShadow(
                    color: Color.fromRGBO(0, 210, 255, 0.35),
                    blurRadius: 16,
                    spreadRadius: 1,
                  ),
                ]
              : [],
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
            prefixIcon: const Icon(LucideIcons.link, color: kCyan),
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
                  icon: const Icon(LucideIcons.arrowLeftCircle, color: kCyan),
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

  Widget _buildEmpty() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          BobbingWidget(
            child: Icon(LucideIcons.folderDown, size: 54, color: Colors.white12),
          ),
          SizedBox(height: 12),
          Text(
            'لا توجد تحميلات حالياً',
            style: TextStyle(color: Colors.white38, fontSize: 15),
          ),
        ],
      ),
    );
  }

  Widget _buildHistory() {
    return ListView.separated(
      itemCount: _downloadsHistory.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final item = _downloadsHistory[index];
        final String path = item['path'] ?? '';
        return FadeSlideIn(
          key: ValueKey(path),
          child: ListTile(
            tileColor: kCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Colors.white10),
            ),
            leading: Icon(_iconForType(item['type']), color: kCyan),
            title: Text(
              item['title'] ?? 'ملف محمّل',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              item['quality'] ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.white60),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isDesktop)
                  IconButton(
                    tooltip: 'إظهار في المجلد',
                    icon: const Icon(Icons.folder_open_rounded, color: kCyan),
                    onPressed: () => _showInFolder(path),
                  ),
                IconButton(
                  tooltip: 'فتح',
                  icon: const Icon(LucideIcons.externalLink, color: kCyan),
                  onPressed: () async {
                    if (path.isNotEmpty && File(path).existsSync()) {
                      await OpenFilex.open(path);
                    } else {
                      _showSnackBar('الملف غير موجود في المسار المحدد.');
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// تحميلات ويندوز الجارية (تكمل حتى لو أُغلقت اللوحة)
  Widget _buildActiveDownloads() {
    return ValueListenableBuilder<List<ActiveDownload>>(
      valueListenable: InAppDownloads.active,
      builder: (context, list, _) {
        if (list.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final d = list[i];
                final bool failed = d.error != null;
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: kCard,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: failed
                          ? Colors.redAccent
                          : const Color.fromRGBO(0, 210, 255, 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              d.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            const SizedBox(height: 6),
                            if (failed)
                              Text('فشل: ${d.error}',
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.redAccent))
                            else ...[
                              LinearProgressIndicator(
                                value: d.progress > 0 ? d.progress : null,
                                minHeight: 6,
                                backgroundColor: Colors.white12,
                                color: kCyan,
                              ),
                              const SizedBox(height: 4),
                              Text(d.text,
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.white60)),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: failed ? 'إخفاء' : 'إلغاء',
                        icon: const Icon(Icons.close_rounded,
                            color: Colors.white54),
                        onPressed: () => failed
                            ? InAppDownloads.dismiss(d)
                            : InAppDownloads.cancel(d),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildFooter() {
    return FadeSlideIn(
      index: 3,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white10),
        ),
        child: Column(
          children: [
            const Text(
              'أم مؤمل 92  |  Umm Mu\'ammal 92',
              style: TextStyle(
                color: kCyan,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'تم التطوير بواسطة حسين عبد المجيد',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Text(
              '© 2026 amulie92  •  جميع الحقوق محفوظة  •  الإصدار $_appVersion',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ],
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
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: TextButton.icon(
              onPressed: _isCheckingUpdate ? null : _checkForUpdates,
              style: TextButton.styleFrom(
                backgroundColor: kCard,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: kCyan, width: 0.8),
                ),
              ),
              icon: _isCheckingUpdate
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: kCyan),
                    )
                  : const Icon(LucideIcons.refreshCw, size: 16, color: kCyan),
              label: const Text(
                'تحديث',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold),
              ),
            ),
          ),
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
                    _buildTipCard(),
                    const SizedBox(height: 14),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _chip('يوتيوب', LucideIcons.video, 0),
                          _chip('فيسبوك', LucideIcons.video, 1),
                          _chip('تيك توك', LucideIcons.video, 2),
                          _chip('X / تويتر', LucideIcons.video, 3),
                          _chip('فيميو', LucideIcons.video, 4),
                          _chip('تيليجرام', LucideIcons.video, 5),
                          _chip('صوت', LucideIcons.music, 6),
                          _chip('صور', LucideIcons.image, 7),
                          _chip('ملفات وبرامج',
                              Icons.insert_drive_file_rounded, 8),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _buildInput(),
                    const SizedBox(height: 14),
                    _buildActiveDownloads(),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        child: _downloadsHistory.isEmpty
                            ? KeyedSubtree(
                                key: const ValueKey('empty'),
                                child: _buildEmpty(),
                              )
                            : KeyedSubtree(
                                key: const ValueKey('history'),
                                child: _buildHistory(),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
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
