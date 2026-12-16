import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'download_core.dart';
import 'extractor_engine.dart';
import 'yt_dlp_engine.dart';
import 'settings_store.dart';
import 'ui_kit.dart';

class DownloadOption {
  final String title;
  final String subtitle;
  final String type; // video | audio | image | file
  final String url;
  final String ext;
  final String? fileName;
  final IconData icon;
  final Object? source; // مصدر المكتبة (يوتيوب)
  final Object? mergeAudio; // ستريم صوت يُدمج مع الفيديو (جودات عالية)
  final bool toMp3; // تحويل الصوت إلى MP3 بعد التحميل
  final String? audioFormat; // صيغة الصوت المطلوبة
  final int size;

  DownloadOption({
    required this.title,
    required this.subtitle,
    required this.type,
    required this.url,
    required this.ext,
    required this.icon,
    this.fileName,
    this.source,
    this.mergeAudio,
    this.toMp3 = false,
    this.audioFormat,
    this.size = 0,
  });
}

class DownloadOptionsSheet extends StatefulWidget {
  final String url;
  final Function(String title, String type, String quality, String savedPath)
      onDownloadStarted;
  final bool compact;

  const DownloadOptionsSheet({
    super.key,
    required this.url,
    required this.onDownloadStarted,
    this.compact = false,
  });

  @override
  State<DownloadOptionsSheet> createState() => _DownloadOptionsSheetState();
}

class _DownloadOptionsSheetState extends State<DownloadOptionsSheet> {
  String _selectedCategory = 'video';
  bool _loading = true;
  String _error = '';
  bool _starting = false;
  String _statusText = '';
  Timer? _tick;
  int _secs = 0;
  static const String _build = 'r8';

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
    _tick?.cancel();
    super.dispose();
  }

  IconData _iconForHeight(int h) {
    if (h >= 1080) return AppIcons.tv;
    if (h >= 720) return AppIcons.video;
    if (h >= 480) return AppIcons.film;
    return AppIcons.smartphone;
  }

  DownloadOption _toOption(MediaOption m) {
    IconData icon;
    if (m.type == 'audio') {
      icon = AppIcons.music;
    } else if (m.type == 'image') {
      icon = AppIcons.image;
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
      source: m.source,
      mergeAudio: m.mergeAudio,
      toMp3: m.toMp3,
      audioFormat: m.audioFormat ?? (m.type == 'audio' ? m.ext : null),
      size: m.size,
      icon: icon,
    );
  }

  Future<void> _fetchOptions() async {
    setState(() {
      _loading = true;
      _error = '';
      _secs = 0;
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _loading) setState(() => _secs++);
    });

    try {
      final r = await ExtractorEngine.extract(widget.url)
          .timeout(const Duration(seconds: 140));
      if (r.isEmpty) throw Exception('لم يتم العثور على وسائط في الرابط');

      if (!mounted) return;
      setState(() {
        _options['video'] = r.videos.map(_toOption).toList();
        _options['audio'] = r.audios.map(_toOption).toList();
        _options['image'] = r.images.map(_toOption).toList();
        _options['file'] = r.files.map(_toOption).toList();
        final preferred = SettingsStore.defaultTab;
        if ((_options[preferred] ?? <DownloadOption>[]).isNotEmpty) {
          _selectedCategory = preferred;
        } else {
          _selectedCategory = ['video', 'audio', 'image', 'file'].firstWhere(
            (k) => _options[k]!.isNotEmpty,
            orElse: () => 'video',
          );
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final detail = describeError(e);
      setState(() {
        _loading = false;
        final trace = ExtractorEngine.debugErrors.isEmpty
            ? '(لا توجد سجلات من المحرك)'
            : ExtractorEngine.debugErrors.join('\n');
        _error =
            'تعذر استخراج الرابط. تأكد أن الفيديو أو الملف عام (ليس خاصاً) وأن الرابط صحيح، ثم أعد المحاولة.\nالسبب: $detail\n\nنسخة $_build\n$trace';
      });
    } finally {
      _tick?.cancel();
    }
  }

  Future<void> _startDownload(DownloadOption option) async {
    setState(() {
      _starting = true;
      _statusText = '';
    });

    try {
      final folder = await getDownloadDirectory();
      final String name =
          (option.fileName != null && option.fileName!.isNotEmpty)
              ? sanitizeName(option.fileName!)
              : 'Mawja_${option.type}_${DateTime.now().millisecondsSinceEpoch}.${option.ext}';
      final target = uniquePath(folder, name);
      final savedName = target.split(Platform.pathSeparator).last;

      if (BackgroundDownloads.supported) {
        final int? tag = option.source != null
            ? ExtractorEngine.streamTag(option.source!)
            : null;
        final int? audioTag = option.mergeAudio != null
            ? ExtractorEngine.streamTag(option.mergeAudio!)
            : null;
        final String? audioUrl = option.mergeAudio != null
            ? ExtractorEngine.streamUrl(option.mergeAudio!)
            : null;
        final bool directMerge = option.mergeAudio is DirectStream;
        final int size = option.source != null
            ? ExtractorEngine.streamSize(option.source!)
            : option.size;
        final int audioSize = option.mergeAudio != null
            ? ExtractorEngine.streamSize(option.mergeAudio!)
            : 0;
        final ok = await BackgroundDownloads.enqueue(
          kind: tag == null
              ? (directMerge ? 'yt_merge' : 'http')
              : (audioTag != null ? 'yt_merge' : 'yt'),
          audioTag: audioTag,
          audioUrl: audioUrl,
          size: size,
          audioSize: audioSize,
          toMp3: option.toMp3 || option.audioFormat == 'mp3',
          mp3Bitrate: SettingsStore.mp3Bitrate,
          url: option.url,
          videoUrl: widget.url,
          tag: tag,
          path: target,
          name: savedName,
          type: option.type,
          title: option.title,
        );
        if (!ok) throw Exception('تعذر تشغيل خدمة التحميل');
        widget.onDownloadStarted(
            savedName, option.type, '${option.title} • بالخلفية', target);
      } else {
        InAppDownloads.start(
          title: option.title,
          type: option.type,
          url: option.url,
          path: target,
          savedName: savedName,
          source: option.source,
          onDone: widget.onDownloadStarted,
        );
      }

      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _statusText = 'تعذر بدء التحميل (${describeError(e)}).';
      });
    }
  }

  Future<void> _showDiagnostics() async {
    final info = await YtDlpEngine.info();
    if (!mounted) return;
    final trace = ExtractorEngine.debugErrors.isEmpty
        ? '(لا توجد سجلات)'
        : ExtractorEngine.debugErrors.join('\n');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141B2D),
        title: const Text('تشخيص', style: TextStyle(fontSize: 16)),
        content: SingleChildScrollView(
          child: SelectableText(
            'نسخة التطبيق: $_build\n$info\n\n$trace',
            style: const TextStyle(fontSize: 12, color: Colors.white70),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentList = _options[_selectedCategory] ?? <DownloadOption>[];
    final maxH =
        MediaQuery.of(context).size.height * (widget.compact ? 0.62 : 0.88);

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
              GestureDetector(
                // ضغطة مطوّلة على العنوان = نافذة تشخيص (نسخة المحرك + مراحل الاستخراج)
                onLongPress: _showDiagnostics,
                child: const Text(
                  'اختر صيغة ودقة التحميل',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
              if (!widget.compact) ...[
                const SizedBox(height: 6),
                Text(
                  widget.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xFF00D2FF)),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  _buildCategoryTab('فيديو', 'video', AppIcons.video),
                  const SizedBox(width: 6),
                  _buildCategoryTab('صوت', 'audio', AppIcons.music),
                  const SizedBox(width: 6),
                  _buildCategoryTab('صور', 'image', AppIcons.image),
                  const SizedBox(width: 6),
                  _buildCategoryTab(
                      'ملفات', 'file', Icons.insert_drive_file_rounded),
                ],
              ),
              const SizedBox(height: 16),
              if (_loading) ...[
                const Center(child: MawjaLogo(size: 56)),
                const SizedBox(height: 12),
                Center(
                  child: Text(
                    'جاري جلب الخيارات المتاحة... ($_secs ث)',
                    style: const TextStyle(fontSize: 13, color: Color(0xFF00D2FF)),
                  ),
                ),
                Center(
                  child: Text(
                    'نسخة $_build',
                    style: const TextStyle(fontSize: 10, color: Colors.white30),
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
                    icon: const Icon(AppIcons.refreshCw,
                        color: Color(0xFF00D2FF), size: 18),
                    label: const Text('إعادة المحاولة',
                        style: TextStyle(color: Color(0xFF00D2FF))),
                  ),
                ),
              ] else if (_starting) ...[
                const Center(child: MawjaLogo(size: 48)),
                const SizedBox(height: 10),
                const Center(
                  child: Text(
                    'جاري بدء التحميل بالخلفية...',
                    style: TextStyle(fontSize: 13, color: Color(0xFF00D2FF)),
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
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Column(
                        children: [
                          const Text(
                            'لا توجد خيارات متاحة لهذا النوع في هذا الرابط.',
                            style:
                                TextStyle(fontSize: 13, color: Colors.white60),
                          ),
                          if (ExtractorEngine.debugErrors.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: SelectableText(
                                ExtractorEngine.debugErrors.join('\n'),
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(
                                    fontSize: 10, color: Colors.white38),
                              ),
                            ),
                        ],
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
                              AppIcons.downloadCloud,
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
        onTap: _starting ? null : () => setState(() => _selectedCategory = key),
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
