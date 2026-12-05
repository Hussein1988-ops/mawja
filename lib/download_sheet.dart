import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';

class DownloadOption {
  final String title;
  final String subtitle;
  final String type; // 'video', 'audio', 'image'
  final String formatId;
  final IconData icon;

  DownloadOption({
    required this.title,
    required this.subtitle,
    required this.type,
    required this.formatId,
    required this.icon,
  });
}

class DownloadOptionsSheet extends StatefulWidget {
  final String url;
  final Function(String title, String type, String quality, String savedPath)
      onDownloadStarted;

  const DownloadOptionsSheet({
    super.key,
    required this.url,
    required this.onDownloadStarted,
  });

  @override
  State<DownloadOptionsSheet> createState() => _DownloadOptionsSheetState();
}

class _DownloadOptionsSheetState extends State<DownloadOptionsSheet> {
  String _selectedCategory = 'video'; // 'video', 'audio', 'image'
  bool _isDownloading = false;
  double _progress = 0.0;
  String _statusText = '';

  final List<DownloadOption> _videoOptions = [
    DownloadOption(
      title: 'فيديو MP4 — 1080p Full HD',
      subtitle: 'جودة عالية جداً • صوت وصورة',
      type: 'video',
      formatId: '1080',
      icon: LucideIcons.tv,
    ),
    DownloadOption(
      title: 'فيديو MP4 — 720p HD',
      subtitle: 'جودة ممتازة وحجم متوازن',
      type: 'video',
      formatId: '720',
      icon: LucideIcons.video,
    ),
    DownloadOption(
      title: 'فيديو MP4 — 480p',
      subtitle: 'توفير بيانات وسرعة تحميل عالية',
      type: 'video',
      formatId: '480',
      icon: LucideIcons.film,
    ),
    DownloadOption(
      title: 'فيديو MP4 — 360p',
      subtitle: 'أصغر حجم مناسب للإنترنت الضعيف',
      type: 'video',
      formatId: '360',
      icon: LucideIcons.smartphone,
    ),
  ];

  final List<DownloadOption> _audioOptions = [
    DownloadOption(
      title: 'صوت MP3 — 320 kbps',
      subtitle: 'نقاوة استوديو عالية جداً',
      type: 'audio',
      formatId: '320',
      icon: LucideIcons.music,
    ),
    DownloadOption(
      title: 'صوت MP3 — 192 kbps',
      subtitle: 'جودة صوت واضحة وحجم مناسب',
      type: 'audio',
      formatId: '192',
      icon: LucideIcons.headphones,
    ),
    DownloadOption(
      title: 'صوت MP3 — 128 kbps',
      subtitle: 'حجم خفيف جداً للمقاطع الطويلة',
      type: 'audio',
      formatId: '128',
      icon: LucideIcons.volume2,
    ),
  ];

  final List<DownloadOption> _imageOptions = [
    DownloadOption(
      title: 'تحميل الصورة بأعلى دقة (Original)',
      subtitle: 'حفظ مباشر إلى مجلد التحميلات',
      type: 'image',
      formatId: 'original',
      icon: LucideIcons.image,
    ),
  ];

  Future<String> _getDownloadDirectory() async {
    if (Platform.isAndroid) {
      final dir = Directory('/storage/emulated/0/Download/Mawja');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir.path;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      return dir.path;
    }
  }

  // استخراج الرابط المباشر عبر خدمة استخراج خارجية عند الحاجة
  Future<String?> _resolveDirectMediaUrl(String sourceUrl, DownloadOption option) async {
    // إذا كان الرابط ينتهي بامتداد ملف مباشر
    final lower = sourceUrl.toLowerCase();
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.mp3') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp')) {
      return sourceUrl;
    }

    // تجربة خدمة استخراج عامة (قد تتطلب ضبط endpoint أو سيرفر خاص للاستقرار)
    try {
      final response = await http.post(
        Uri.parse('https://api.cobalt.tools/'),
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'url': sourceUrl,
          'downloadMode': option.type == 'audio' ? 'audio' : 'auto',
          'videoQuality': option.formatId == 'original' ? 'max' : option.formatId,
        }),
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final jsonData = jsonDecode(response.body);
        if (jsonData is Map && jsonData['url'] != null) {
          return jsonData['url'].toString();
        }
        if (jsonData is Map && jsonData['picker'] is List && (jsonData['picker'] as List).isNotEmpty) {
          final firstItem = (jsonData['picker'] as List).first;
          if (firstItem is Map && firstItem['url'] != null) {
            return firstItem['url'].toString();
          }
        }
      }
    } catch (_) {
      // نتجاهل خطأ الاتصال بالخدمة الخارجية ونظهر رسالة واضحة للمستخدم
    }
    return null;
  }

  Future<void> _startDownload(DownloadOption option) async {
    setState(() {
      _isDownloading = true;
      _progress = 0.0;
      _statusText = 'جاري استخراج الرابط المباشر...';
    });

    try {
      final directUrl = await _resolveDirectMediaUrl(widget.url, option);
      if (directUrl == null || directUrl.isEmpty) {
        if (!mounted) return;
        setState(() {
          _isDownloading = false;
          _statusText =
              'تعذر استخراج رابط وسائط مباشر لهذا الرابط. المنصة قد تمنع التحميل المباشر أو تتطلب ربط خدمة استخراج (yt-dlp).';
        });
        return;
      }

      if (!mounted) return;
      setState(() {
        _statusText = 'جاري تحميل ${option.title}...';
      });

      final folderPath = await _getDownloadDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final String extension = option.type == 'audio'
          ? 'mp3'
          : option.type == 'image'
              ? 'jpg'
              : 'mp4';
      final String fileName = 'Mawja_${option.type}_$timestamp.$extension';
      final String filePath = '$folderPath/$fileName';

      await Dio().download(
        directUrl,
        filePath,
        options: Options(
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
          },
        ),
        onReceiveProgress: (received, total) {
          if (total > 0 && mounted) {
            setState(() {
              _progress = received / total;
              _statusText =
                  'جاري التحميل... ${(_progress * 100).toStringAsFixed(0)}%';
            });
          }
        },
      );

      final file = File(filePath);
      final fileSize = await file.length();
      // فحص بسيط: إذا الملف صغير جداً (أقل من 5 كيلوبايت) غالباً ليس ملف فيديو/صوت صالح
      if (fileSize < 5000) {
        if (await file.exists()) {
          await file.delete();
        }
        if (!mounted) return;
        setState(() {
          _isDownloading = false;
          _statusText =
              'الملف المستلم غير صالح للتشغيل (حجمه صغير جداً أو صفحة ويب وليس ملف وسائط).';
        });
        return;
      }

      if (!mounted) return;
      widget.onDownloadStarted(
        fileName,
        option.type,
        option.title,
        filePath,
      );
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _statusText =
            'فشل التحميل؛ تأكد من صحة الرابط أو اتصال الإنترنت.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentList = _selectedCategory == 'video'
        ? _videoOptions
        : _selectedCategory == 'audio'
            ? _audioOptions
            : _imageOptions;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: const BoxDecoration(
          color: Color(0xFF151C2C),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 45,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'اختر صيغة ودقة التحميل',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFF00D2FF)),
            ),
            const SizedBox(height: 16),

            Row(
              children: [
                _buildCategoryTab('فيديو', 'video', LucideIcons.video),
                const SizedBox(width: 8),
                _buildCategoryTab('صوت MP3', 'audio', LucideIcons.music),
                const SizedBox(width: 8),
                _buildCategoryTab('صور', 'image', LucideIcons.image),
              ],
            ),
            const SizedBox(height: 16),

            if (_isDownloading) ...[
              LinearProgressIndicator(
                value: _progress > 0 ? _progress : null,
                backgroundColor: Colors.white12,
                color: const Color(0xFF00D2FF),
              ),
              const SizedBox(height: 10),
              Center(
                child: Text(
                  _statusText,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Color(0xFF00D2FF)),
                ),
              ),
              const SizedBox(height: 12),
            ] else ...[
              if (_statusText.isNotEmpty) ...[
                Text(
                  _statusText,
                  style: const TextStyle(fontSize: 12, color: Colors.amberAccent),
                ),
                const SizedBox(height: 10),
              ],
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: currentList.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final item = currentList[index];
                    return ListTile(
                      tileColor: const Color(0xFF0B0F19),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: Colors.white10),
                      ),
                      leading: Icon(item.icon, color: const Color(0xFF00D2FF)),
                      title: Text(
                        item.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      subtitle: Text(
                        item.subtitle,
                        style: const TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      trailing: const Icon(
                        LucideIcons.downloadCloud,
                        color: Color(0xFF00D2FF),
                      ),
                      onTap: () => _startDownload(item),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryTab(String label, String key, IconData icon) {
    final bool active = _selectedCategory == key;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedCategory = key),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF00D2FF) : const Color(0xFF0B0F19),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? const Color(0xFF00D2FF) : Colors.white12,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: active ? Colors.black : Colors.white70,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: active ? Colors.black : Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
