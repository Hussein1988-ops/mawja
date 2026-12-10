import 'dart:io';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'download_core.dart';
import 'hu92_player.dart';
import 'ui_kit.dart';

/// قسمان: "جارية" و"المكتملة" (والمكتملة مفصولة: فيديو / صوت / صور / ملفات)
class DownloadsPanel extends StatefulWidget {
  final void Function(String message) onMessage;
  const DownloadsPanel({super.key, required this.onMessage});

  @override
  State<DownloadsPanel> createState() => _DownloadsPanelState();
}

class _DownloadsPanelState extends State<DownloadsPanel> {
  int _main = 0; // 0 = جارية ، 1 = المكتملة
  String _type = 'video';

  bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  IconData _iconFor(String type) {
    switch (type) {
      case 'audio':
        return AppIcons.music;
      case 'image':
        return AppIcons.image;
      case 'file':
        return Icons.insert_drive_file_rounded;
      default:
        return AppIcons.video;
    }
  }

  String _typeLabel(String type) {
    switch (type) {
      case 'audio':
        return 'صوت';
      case 'image':
        return 'صور';
      case 'file':
        return 'ملفات';
      default:
        return 'فيديو';
    }
  }

  String _sizeText(String path) {
    try {
      final len = File(path).lengthSync();
      return '${(len / 1048576).toStringAsFixed(1)} MB';
    } catch (_) {
      return '';
    }
  }

  String _dateText(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}/${two(d.month)}/${two(d.day)}  ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<DownloadRecord>>(
      valueListenable: DownloadsStore.records,
      builder: (context, all, _) {
        final active = all.where((r) => r.state != 'done').toList();
        final done = all.where((r) => r.state == 'done').toList()
          ..sort((a, b) => b.time.compareTo(a.time));
        final counts = <String, int>{
          'video': 0,
          'audio': 0,
          'image': 0,
          'file': 0,
        };
        for (final r in done) {
          counts[r.type] = (counts[r.type] ?? 0) + 1;
        }
        final shown = done.where((r) => r.type == _type).toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _mainTab('جارية', active.length, 0, Icons.downloading_rounded),
                const SizedBox(width: 8),
                _mainTab('المكتملة', done.length, 1, Icons.check_circle_rounded),
              ],
            ),
            const SizedBox(height: 10),
            if (_main == 1) ...[
              _typeRow(counts),
              const SizedBox(height: 10),
            ],
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: KeyedSubtree(
                  key: ValueKey(_main == 0 ? 'active' : 'done_$_type'),
                  child: _main == 0 ? _activeList(active) : _doneList(shown),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  // ---------------------- الأقسام الرئيسية ----------------------
  Widget _mainTab(String label, int count, int index, IconData icon) {
    final bool active = _main == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _main = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: active ? kCyan : kCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: active ? kCyan : Colors.white12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: active ? Colors.black : Colors.white70),
              const SizedBox(width: 6),
              Text(
                '$label ($count)',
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

  Widget _typeRow(Map<String, int> counts) {
    Widget chip(String type) {
      final bool active = _type == type;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _type = type),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            decoration: BoxDecoration(
              color: active ? const Color.fromRGBO(0, 210, 255, 0.18) : kCard,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: active ? kCyan : Colors.white10),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  Icon(_iconFor(type),
                      size: 14, color: active ? kCyan : Colors.white54),
                  const SizedBox(width: 5),
                  Text(
                    '${_typeLabel(type)} (${counts[type] ?? 0})',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: active ? kCyan : Colors.white60,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        chip('video'),
        const SizedBox(width: 6),
        chip('audio'),
        const SizedBox(width: 6),
        chip('image'),
        const SizedBox(width: 6),
        chip('file'),
      ],
    );
  }

  Widget _empty(String text, IconData icon) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          BobbingWidget(child: Icon(icon, size: 50, color: Colors.white12)),
          const SizedBox(height: 10),
          Text(text, style: const TextStyle(color: Colors.white38, fontSize: 14)),
        ],
      ),
    );
  }

  // ---------------------- جارية ----------------------
  void _cancel(DownloadRecord r) {
    if (BackgroundDownloads.supported) {
      BackgroundDownloads.cancel(r.id);
    } else {
      InAppDownloads.cancel(r.id);
    }
    DownloadsStore.remove(r.id);
  }

  Widget _activeList(List<DownloadRecord> list) {
    if (list.isEmpty) {
      return _empty('لا توجد تحميلات جارية', AppIcons.downloadCloud);
    }
    return ListView.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final r = list[i];
        final bool failed = r.state == 'failed';
        return FadeSlideIn(
          key: ValueKey('a${r.id}'),
          child: Container(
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
                Icon(_iconFor(r.type), color: failed ? Colors.redAccent : kCyan),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      const SizedBox(height: 6),
                      if (failed)
                        Text('فشل: ${r.error ?? ''}',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.redAccent))
                      else ...[
                        LinearProgressIndicator(
                          value: r.progress > 0 ? r.progress : null,
                          minHeight: 6,
                          backgroundColor: Colors.white12,
                          color: kCyan,
                        ),
                        const SizedBox(height: 4),
                        Text(r.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11, color: Colors.white60)),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: failed ? 'إخفاء' : 'إلغاء',
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  onPressed: () =>
                      failed ? DownloadsStore.remove(r.id) : _cancel(r),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ---------------------- مكتملة ----------------------
  /// فيديو وصوت → المشغل الداخلي Hu92player، والباقي → التطبيق الافتراضي
  Future<void> _openRecord(DownloadRecord r, List<DownloadRecord> list) async {
    if (!File(r.path).existsSync()) {
      widget.onMessage('الملف غير موجود في المسار المحدد.');
      DownloadsStore.reconcile();
      return;
    }
    if (r.type == 'video' || r.type == 'audio') {
      final playable = list
          .where((x) => x.type == r.type && File(x.path).existsSync())
          .toList();
      final items = playable
          .map((x) => Hu92Item(
                path: x.path,
                title: x.name,
                isAudio: x.type == 'audio',
              ))
          .toList();
      final idx = playable.indexWhere((x) => x.id == r.id);
      await Hu92Player.open(context, items: items, index: idx < 0 ? 0 : idx);
    } else {
      await OpenFilex.open(r.path);
    }
  }

  Future<void> _confirmDelete(DownloadRecord r) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('حذف', style: TextStyle(fontSize: 18)),
        content: Text(r.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'list'),
            child: const Text('من القائمة فقط'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'file'),
            child: const Text('حذف الملف أيضاً',
                style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (choice == 'list') {
      DownloadsStore.remove(r.id);
    } else if (choice == 'file') {
      DownloadsStore.remove(r.id, deleteFile: true);
    }
  }

  Widget _doneList(List<DownloadRecord> list) {
    if (list.isEmpty) {
      return _empty(
          'لا توجد ملفات ${_typeLabel(_type)} مكتملة', _iconFor(_type));
    }
    return ListView.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final r = list[i];
        final size = _sizeText(r.path);
        return FadeSlideIn(
          key: ValueKey('d${r.id}'),
          child: ListTile(
            tileColor: kCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Colors.white10),
            ),
            leading: Icon(_iconFor(r.type), color: kCyan),
            title: Text(
              r.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              '${r.title}${size.isEmpty ? '' : '  •  $size'}\n${_dateText(r.time)}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.white60),
            ),
            isThreeLine: true,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isDesktop)
                  IconButton(
                    tooltip: 'إظهار في المجلد',
                    icon: const Icon(Icons.folder_open_rounded, color: kCyan),
                    onPressed: () => showInFolder(r.path),
                  ),
                IconButton(
                  tooltip: r.type == 'video' || r.type == 'audio' ? 'تشغيل' : 'فتح',
                  icon: Icon(
                      r.type == 'video' || r.type == 'audio'
                          ? Icons.play_circle_fill_rounded
                          : AppIcons.externalLink,
                      color: kCyan),
                  onPressed: () => _openRecord(r, list),
                ),
                IconButton(
                  tooltip: 'حذف',
                  icon: const Icon(Icons.delete_outline_rounded,
                      color: Colors.white54),
                  onPressed: () => _confirmDelete(r),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
