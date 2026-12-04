import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'download_sheet.dart';

void main() {
  runApp(const MawjaApp());
}

class MawjaApp extends StatelessWidget {
  const MawjaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'موجة | Mawja',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0F19),
        primaryColor: const Color(0xFF00D2FF),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00D2FF),
          secondary: Color(0xFF3A7BD5),
          surface: Color(0xFF151C2C),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0B0F19),
          elevation: 0,
        ),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: HomeScreen(),
      ),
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
  String _appVersion = '1.0.0';
  bool _isCheckingUpdate = false;
  StreamSubscription? _intentSub;
  final List> _downloadsHistory = [];

  // ⚠️ استبدل YOUR_USERNAME باسم حسابك الحقيقي على GitHub
  final String _githubVersionUrl =
      'https://raw.githubusercontent.com/YOUR_USERNAME/mawja-app/main/version.json';

  @override
  void initState() {
    super.initState();
    _loadAppVersion();
    _initSharingListener();
  }

  Future<void> _loadAppVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() {
        _appVersion = info.version;
      });
    }
  }

  // استقبال الروابط عند الضغط على "مشاركة" من التطبيقات الأخرى
  void _initSharingListener() {
    ReceiveSharingIntent.instance.getInitialMedia().then((value) {
      if (value.isNotEmpty && value.first.path.isNotEmpty) {
        _openDownloadSheet(value.first.path);
      }
      ReceiveSharingIntent.instance.reset();
    });

    _intentSub = ReceiveSharingIntent.instance.getMediaStream().listen((value) {
      if (value.isNotEmpty && value.first.path.isNotEmpty) {
        _openDownloadSheet(value.first.path);
      }
    });
  }

  // فتح نافذة اختيار الصيغة والدقة (فيديو / صوت MP3 / صور)
  void _openDownloadSheet(String rawInput) {
    final cleanInput = rawInput.trim();
    if (cleanInput.isEmpty) {
      _showSnackBar('⚠️ يرجى مشاركة رابط أو لصقه أولاً.');
      return;
    }

    // استخراج الرابط إذا كان النص يحتوي على كلام إضافي مع الرابط
    final urlMatch = RegExp(r'(https?://[^\s]+)').firstMatch(cleanInput);
    final extractedUrl = urlMatch != null ? urlMatch.group(0)! : cleanInput;

    _urlController.text = extractedUrl;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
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
          _showSnackBar('✅ تم حفظ الملف في مجلد Download/Mawja');
        },
      ),
    );
  }

  // فحص التحديثات من GitHub
  Future<void> _checkForUpdates() async {
    setState(() => _isCheckingUpdate = true);
    try {
      final response = await http.get(Uri.parse(_githubVersionUrl));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final String latestVersion = data['version'].toString().trim();
        final String apkUrl = data['apk_url'].toString().trim();
        final String releaseNotes =
            data['notes']?.toString() ?? 'تحسينات في سرعة التحميل ودعم المنصات.';

        if (latestVersion != _appVersion) {
          if (!mounted) return;
          _showUpdateDialog(latestVersion, apkUrl, releaseNotes);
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

  // نافذة تحميل وتثبيت التحديث الجديد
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
      ),
    );
  }

  IconData _iconForType(String? type) {
    switch (type) {
      case 'audio':
        return LucideIcons.music;
      case 'image':
        return LucideIcons.image;
      default:
        return LucideIcons.video;
    }
  }

  @override
  void dispose() {
    _intentSub?.cancel();
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF00D2FF), Color(0xFF3A7BD5)],
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(LucideIcons.waves, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 12),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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
                backgroundColor: const Color(0xFF151C2C),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: Color(0xFF00D2FF), width: 0.8),
                ),
              ),
              icon: _isCheckingUpdate
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00D2FF)),
                    )
                  : const Icon(LucideIcons.refreshCw, size: 16, color: Color(0xFF00D2FF)),
              label: const Text(
                'تحديث',
                style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(18.0),
        child: Column(
          children: [
            // بطاقة الإرشاد السريع للمشاركة
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    const Color(0xFF00D2FF).withOpacity(0.15),
                    const Color(0xFF3A7BD5).withOpacity(0.05),
                  ],
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF00D2FF).withOpacity(0.3)),
              ),
              child: const Row(
                children: [
                  Icon(LucideIcons.share2, color: Color(0xFF00D2FF), size: 30),
                  SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      'اضغط "مشاركة" من يوتيوب، فيسبوك، تيك توك، أو إنستغرام واختر تطبيق (موجة) لتظهر لك خيارات الفيديو والصوت والصور فوراً!',
                      style: TextStyle(fontSize: 13, height: 1.5, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // حقل إدخال / لصق الرابط
            TextField(
              controller: _urlController,
              decoration: InputDecoration(
                hintText: 'أو الصق رابط الفيديو / الصوت / الصورة هنا...',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                filled: true,
                fillColor: const Color(0xFF151C2C),
                prefixIcon: const Icon(LucideIcons.link, color: Color(0xFF00D2FF)),
                suffixIcon: IconButton(
                  icon: const Icon(LucideIcons.arrowLeftCircle, color: Color(0xFF00D2FF)),
                  onPressed: () => _openDownloadSheet(_urlController.text),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 18),

            // سجل التحميلات الأخيرة
            Expanded(
              child: _downloadsHistory.isEmpty
                  ? const Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(LucideIcons.folderDown, size: 54, color: Colors.white12),
                          SizedBox(height: 12),
                          Text(
                            'لا توجد تحميلات نشطة حالياً',
                            style: TextStyle(color: Colors.white38, fontSize: 15),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: _downloadsHistory.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final item = _downloadsHistory[index];
                        return ListTile(
                          tileColor: const Color(0xFF151C2C),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: const BorderSide(color: Colors.white10),
                          ),
                          leading: Icon(
                            _iconForType(item['type']),
                            color: const Color(0xFF00D2FF),
                          ),
                          title: Text(
                            item['title'] ?? 'ملف محمّل',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          subtitle: Text(
                            item['quality'] ?? '',
                            style: const TextStyle(fontSize: 11, color: Colors.white60),
                          ),
                          trailing: IconButton(
                            icon: const Icon(LucideIcons.externalLink, color: Color(0xFF00D2FF)),
                            onPressed: () async {
                              if (item['path'] != null && File(item['path']!).existsSync()) {
                                await OpenFilex.open(item['path']!);
                              } else {
                                _showSnackBar('الملف غير موجود في المسار المحدد.');
                              }
                            },
                          ),
                        );
                      },
                    ),
            ),

            const SizedBox(height: 12),

            // الختم الرسمي للشركة والمطور
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF151C2C),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white10),
              ),
              child: Column(
                children: [
                  const Text(
                    'أم مؤمل 92  |  Umm Mu\'ammal 92',
                    style: TextStyle(
                      color: Color(0xFF00D2FF),
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'تطوير وبرمجة: حسين عبد المجيد  •  الإصدار $_appVersion',
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
