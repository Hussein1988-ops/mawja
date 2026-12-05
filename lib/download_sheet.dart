import 'dart:io';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';
import 'extractor_engine.dart';
import 'ui_kit.dart';

class DownloadOption {
  final String title;
  final String subtitle;
  final String type; // video | audio | image | file
  final String url;
  final String ext;
  final String? fileName;
  final IconData icon;

  DownloadOption({
    required this.title,
    required this.subtitle,
    required this.type,
    required this.url,
    required this.ext,
    required this.icon,
    this.fileName,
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
  bool _loading = true;
  String _error = '';
  bool _isDownloading = false;
  double _progress = 0.0;
  String _statusText = '';
  CancelToken? _token;
  final Stopwatch _sw = Stopwatch()..start();

  final Map<String, List<DownloadOption>> _options = {
    'video': <DownloadOption>[],
    'audio': <DownloadOption>[],
    'image': <DownloadOption>[],
    'file': <DownloadOption>[],
  };

  @override
  void initState() {
    super.initState();
    _fetchOptions();
  }

  @override
  void dispose() {
    _token?.cancel();
    super.dispose();
  }

  String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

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
    } else if (m.type == 'file') {
      icon = Icons.insert_drive_file_rounded;
    } else {
      icon = _iconForHeight(m.height);
    }
    return DownloadOption(
      title: m.title,
      subtitle: m.subtitle,
      type: m.type,
      url: m.url,
      ext: m.ext,
      fileName: m.fileName,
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
        _options['video'] = r.videos.map(_toOption).toList();
        _options['audio'] = r.audios.map(_toOption).toList();
        _options['image'] = r.images.map(_toOption).toList();
        _options['file'] = r.files.map(_toOption).toList();
        _selectedCategory = ['video', 'audio', 'image', 'file'].firstWhere(
          (k) => _options[k]!.isNotEmpty,
          orElse: () => 'video',
        );
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'تعذر استخراج الرابط. تأكد أن الفيديو أو الملف عام (ليس خاصاً) وأن الرابط صحيح، ثم أعد المحاولة.';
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
    } else {
      // ويندوز / لينكس / ماك: مجلد التنزيلات داخل مجلد Mawja
      try {
        final dl = await getDownloadsDirectory();
        if (dl != null) {
          final dir = Directory('${dl.path}${Platform.pathSeparator}Mawja');
          if (!await dir.exists()) {
            await dir.create(recursive: true);
          }
          return dir.path;
        }
      } catch (_) {}
    }
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  /// يمنع استبدال ملف موجود: يضيف _1 _2 ... للاسم
  String _uniquePath(String folder, String name) {
    final sep = Platform.pathSeparator;
    final first = '$folder$sep$name';
    if (!File(first).existsSync()) return first;
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    var i = 1;
    while (File('$folder$sep${base}_$i$ext').existsSync()) {
      i++;
    }
    return '$folder$sep${base}_$i$ext';
  }

  Future<void> _deletePartial(String? path) async {
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> _startDownload(DownloadOption option) async {
    final token = CancelToken();
    String? filePath;
    setState(() {
      _isDownloading = true;
      _progress = 0.0;
      _statusText = 'جاري التحضير...';
      _token = token;
    });

    try {
      final folderPath = await _getDownloadDirectory();
      String name;
      if (option.fileName != null && option.fileName!.isNotEmpty) {
        name = option.fileName!.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      } else {
        name =
            'Mawja_${option.type}_${DateTime.now().millisecondsSinceEpoch}.${option.ext}';
      }
      final target = _uniquePath(folderPath, name);
      filePath = target;
      final savedName = target.split(Platform.pathSeparator).last;

      await Dio().download(
        option.url,
        target,
        cancelToken: token,
        options: Options(
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
          },
        ),
        onReceiveProgress: (received, total) {
          if (!mounted) return;
          if (_sw.elapsedMilliseconds < 120) return;
          _sw.reset();
          _sw.start();
          setState(() {
            if (total > 0) {
              _progress = received / total;
              _statusText =
                  '${(_progress * 100).toStringAsFixed(0)}%  •  ${_mb(received)} / ${_mb(total)}';
            } else {
              _statusText = 'تم تحميل ${_mb(received)}';
            }
          });
        },
      );

      final size = await File(target).length();
      if ((option.type == 'video' || option.type == 'audio') && size < 5000) {
        await _deletePartial(target);
        if (!mounted) return;
        setState(() {
          _isDownloading = false;
          _statusText =
              'الملف المستلم غير صالح (حجمه صغير جداً). جرّب جودة أخرى.';
        });
        return;
      }

      if (!mounted) return;
      widget.onDownloadStarted(savedName, option.type, option.title, target);
      Navigator.pop(context);
    } on DioException catch (e) {
      await _deletePartial(filePath);
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _statusText = CancelToken.isCancel(e)
            ? 'تم إلغاء التحميل.'
            : 'فشل التحميل؛ جرّب خياراً آخر أو أعد المحاولة.';
      });
    } catch (e) {
      await _deletePartial(filePath);
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _statusText = 'فشل التحميل؛ جرّب خياراً آخر أو أعد المحاولة.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentList = _options[_selectedCategory] ?? <DownloadOption>[];
    final maxH = MediaQuery.of(context).size.height * 0.88;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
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
                  const SizedBox(width: 6),
                  _buildCategoryTab('صوت', 'audio', LucideIcons.music),
                  const SizedBox(width: 6),
                  _buildCategoryTab('صور', 'image', LucideIcons.image),
                  const SizedBox(width: 6),
                  _buildCategoryTab(
                      'ملفات', 'file', Icons.insert_drive_file_rounded),
                ],
              ),
              const SizedBox(height: 16),
              if (_loading) ...[
                const Center(child: MawjaLogo(size: 56)),
                const SizedBox(height: 12),
                const Center(
                  child: Text(
                    'جاري جلب الخيارات المتاحة...',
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
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B0F19),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    children: [
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(begin: 0, end: _progress),
                        duration: const Duration(milliseconds: 250),
                        builder: (context, v, _) => ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: _progress > 0 ? v : null,
                            minHeight: 8,
                            backgroundColor: Colors.white12,
                            color: const Color(0xFF00D2FF),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _statusText,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 13, color: Color(0xFF00D2FF)),
                      ),
                      const SizedBox(height: 6),
                      TextButton.icon(
                        onPressed: () => _token?.cancel(),
                        icon: const Icon(Icons.close_rounded,
                            size: 18, color: Colors.redAccent),
                        label: const Text('إلغاء',
                            style: TextStyle(color: Colors.redAccent)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ] else ...[
                if (_statusText.isNotEmpty) ...[
                  Text(
                    _statusText,
                    style: const TextStyle(
                        fontSize: 12, color: Colors.amberAccent),
                  ),
                  const SizedBox(height: 10),
                ],
                if (currentList.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        'لا توجد خيارات متاحة لهذا النوع في هذا الرابط.',
                        style: TextStyle(fontSize: 13, color: Colors.white60),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      key: ValueKey('list_$_selectedCategory'),
                      shrinkWrap: true,
                      itemCount: currentList.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final item = currentList[index];
                        return FadeSlideIn(
                          key: ValueKey('$_selectedCategory-$index'),
                          index: index,
                          child: ListTile(
                            tileColor: const Color(0xFF0B0F19),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(color: Colors.white10),
                            ),
                            leading:
                                Icon(item.icon, color: const Color(0xFF00D2FF)),
                            title: Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Text(
                              item.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.white60),
                            ),
                            trailing: const Icon(
                              LucideIcons.downloadCloud,
                              color: Color(0xFF00D2FF),
                            ),
                            onTap: () => _startDownload(item),
                          ),
                        );
                      },
                    ),
                  ),
              ],
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryTab(String label, String key, IconData icon) {
    final bool active = _selectedCategory == key;
    final int count = _options[key]?.length ?? 0;
    final bool dim = !_loading && _error.isEmpty && count == 0;

    return Expanded(
      child: GestureDetector(
        onTap: _isDownloading
            ? null
            : () => setState(() => _selectedCategory = key),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF00D2FF) : const Color(0xFF0B0F19),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? const Color(0xFF00D2FF) : Colors.white12,
            ),
          ),
          child: Opacity(
            opacity: dim && !active ? 0.4 : 1.0,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 15,
                    color: active ? Colors.black : Colors.white70,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: active ? Colors.black : Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
