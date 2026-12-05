import 'dart:io';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'extractor_engine.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';

class DownloadOption {
  final String title;
  final String subtitle;
  final String type; // 'video', 'audio', 'image'
  final String url; // الرابط المباشر القادم من السيرفر
  final String ext;
  final IconData icon;

  DownloadOption({
    required this.title,
    required this.subtitle,
    required this.type,
    required this.url,
    required this.ext,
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
  String _selectedCategory = 'video';
  bool _loading = true; // جاري جلب الجودات من السيرفر
  String _error = '';
  bool _isDownloading = false;
  double _progress = 0.0;
  String _statusText = '';

  List<DownloadOption> _videoOptions = [];
  List<DownloadOption> _audioOptions = [];
  List<DownloadOption> _imageOptions = [];

  @override
  void initState() {
    super.initState();
    _fetchOptions();
  }

  IconData _iconForHeight(int h) {
    if (h >= 1080) return LucideIcons.tv;
    if (h >= 720) return LucideIcons.video;
    if (h >= 480) return LucideIcons.film;
    return LucideIcons.smartphone;
  }

  DownloadOption _toOption(MediaOption m) {
    IconData icon;
    if (m.type == 'audio') {
      icon = LucideIcons.music;
    } else if (m.type == 'image') {
      icon = LucideIcons.image;
    } else {
      icon = _iconForHeight(m.height);
    }
    return DownloadOption(
      title: m.title,
      subtitle: m.subtitle,
      type: m.type,
      url: m.url,
      ext: m.ext,
      icon: icon,
    );
  }

  /// يستخدم المحرّك الداخلي لاستخراج الروابط
  Future<void> _fetchOptions() async {
    setState(() {
      _loading = true;
      _error = '';
    });

    try {
      final r = await ExtractorEngine.extract(widget.url);
      if (r.isEmpty) throw Exception('no media found');

      if (!mounted) return;
      setState(() {
        _videoOptions = r.videos.map(_toOption).toList();
        _audioOptions = r.audios.map(_toOption).toList();
        _imageOptions = r.images.map(_toOption).toList();
        // افتح أول تبويب فيه نتائج
        if (_videoOptions.isEmpty) {
          _selectedCategory = _audioOptions.isNotEmpty ? 'audio' : 'image';
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'تعذر استخراج الرابط. تأكد أن الفيديو عام (ليس خاصاً) وأن الرابط صحيح، ثم أعد المحاولة.';
      });
    }
  }

  Future<String> _getDownloadDirectory() async {
    if (Platform.isAndroid) {
      try {
        final dir = Directory('/storage/emulated/0/Download/Mawja');
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        // اختبار الكتابة (أندرويد 11+ قد يمنعها)
        final test = File('${dir.path}/.test');
        await test.writeAsString('1');
        await test.delete();
        return dir.path;
      } catch (_) {
        final ext = await getExternalStorageDirectory();
        if (ext != null) return ext.path;
      }
    }
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  Future<void> _startDownload(DownloadOption option) async {
    setState(() {
      _isDownloading = true;
      _progress = 0.0;
      _statusText = 'جاري تحميل ${option.title}...';
    });

    try {
      final folderPath = await _getDownloadDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final String fileName = 'Mawja_${option.type}_$timestamp.${option.ext}';
      final String filePath = '$folderPath/$fileName';

      await Dio().download(
        option.url,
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
      if (fileSize < 5000) {
        if (await file.exists()) {
          await file.delete();
        }
        if (!mounted) return;
        setState(() {
          _isDownloading = false;
          _statusText =
              'الملف المستلم غير صالح (حجمه صغير جداً). جرّب جودة أخرى.';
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
        _statusText = 'فشل التحميل؛ جرّب جودة أخرى أو أعد المحاولة.';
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
                _buildCategoryTab('صوت', 'audio', LucideIcons.music),
                const SizedBox(width: 8),
                _buildCategoryTab('صور', 'image', LucideIcons.image),
              ],
            ),
            const SizedBox(height: 16),
            if (_loading) ...[
              const LinearProgressIndicator(
                backgroundColor: Colors.white12,
                color: Color(0xFF00D2FF),
              ),
              const SizedBox(height: 10),
              const Center(
                child: Text(
                  'جاري جلب الجودات المتاحة...',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Color(0xFF00D2FF)),
                ),
              ),
              const SizedBox(height: 12),
            ] else if (_error.isNotEmpty) ...[
              Text(
                _error,
                style: const TextStyle(fontSize: 13, color: Colors.amberAccent),
              ),
              const SizedBox(height: 10),
              Center(
                child: TextButton.icon(
                  onPressed: _fetchOptions,
                  icon: const Icon(LucideIcons.refreshCw,
                      color: Color(0xFF00D2FF), size: 18),
                  label: const Text('إعادة المحاولة',
                      style: TextStyle(color: Color(0xFF00D2FF))),
                ),
              ),
            ] else if (_isDownloading) ...[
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
              if (currentList.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: Text(
                      'لا توجد خيارات متاحة لهذا النوع في هذا الرابط.',
                      style: const TextStyle(fontSize: 13, color: Colors.white60),
                    ),
                  ),
                )
              else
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
                        leading:
                            Icon(item.icon, color: const Color(0xFF00D2FF)),
                        title: Text(
                          item.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          item.subtitle,
                          style: const TextStyle(
                              fontSize: 12, color: Colors.white60),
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
