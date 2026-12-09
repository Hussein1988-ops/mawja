import 'dart:io';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'download_core.dart';
import 'mp3_converter.dart';
import 'settings_store.dart';
import 'ui_kit.dart';

/// شاشة خيارات البرنامج
class SettingsScreen extends StatefulWidget {
  final String appVersion;
  final Future<void> Function() onCheckUpdate;
  const SettingsScreen({
    super.key,
    required this.appVersion,
    required this.onCheckUpdate,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Widget _section(String title, List<Widget> children) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  color: kCyan, fontWeight: FontWeight.bold, fontSize: 14)),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _choice(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: kCyan,
      backgroundColor: kBg,
      labelStyle: TextStyle(
        color: selected ? Colors.black : Colors.white70,
        fontWeight: FontWeight.bold,
        fontSize: 12.5,
      ),
      side: BorderSide(color: selected ? kCyan : Colors.white12),
    );
  }

  Widget _action(IconData icon, String label, String sub, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(icon, color: kCyan, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13.5)),
                  if (sub.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(sub,
                          style: const TextStyle(
                              fontSize: 11.5, color: Colors.white54)),
                    ),
                ],
              ),
            ),
            const Icon(Icons.chevron_left_rounded, color: Colors.white38),
          ],
        ),
      ),
    );
  }

  Future<void> _clearDone() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('مسح المكتملة', style: TextStyle(fontSize: 18)),
        content: const Text('تريد مسح قائمة التحميلات المكتملة؟',
            style: TextStyle(color: Colors.white70)),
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
            onPressed: () => Navigator.pop(ctx, 'files'),
            child: const Text('مع حذف الملفات',
                style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (choice == 'list') {
      DownloadsStore.clearDone();
    } else if (choice == 'files') {
      DownloadsStore.clearDone(deleteFiles: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('خيارات البرنامج',
            style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              _section('التحميل', [
                const Text('التبويب الافتراضي في لوحة التحميل',
                    style: TextStyle(fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    _choice('فيديو', SettingsStore.defaultTab == 'video', () async {
                      await SettingsStore.setDefaultTab('video');
                      if (mounted) setState(() {});
                    }),
                    _choice('صوت', SettingsStore.defaultTab == 'audio', () async {
                      await SettingsStore.setDefaultTab('audio');
                      if (mounted) setState(() {});
                    }),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('جودة تحويل MP3', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 8),
                if (Mp3Converter.supported)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final b in const [128, 192, 256, 320])
                        _choice('$b kbps', SettingsStore.mp3Bitrate == b,
                            () async {
                          await SettingsStore.setMp3Bitrate(b);
                          if (mounted) setState(() {});
                        }),
                    ],
                  )
                else
                  const Text(
                    'التحويل إلى MP3 غير متاح على هذا الجهاز حالياً.',
                    style: TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                const SizedBox(height: 16),
                const Text('مجلد الحفظ', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 6),
                FutureBuilder<String>(
                  future: getDownloadDirectory(),
                  builder: (context, snap) {
                    final path = snap.data ?? '...';
                    return Row(
                      children: [
                        Expanded(
                          child: Text(path,
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.white60)),
                        ),
                        if (_isDesktop && snap.data != null)
                          IconButton(
                            tooltip: 'فتح المجلد',
                            icon: const Icon(Icons.folder_open_rounded,
                                color: kCyan),
                            onPressed: () => openFolder(path),
                          ),
                      ],
                    );
                  },
                ),
              ]),
              _section('التطبيق', [
                if (Platform.isAndroid)
                  _action(
                    Icons.notifications_active_rounded,
                    'الإشعارات والبطارية',
                    'افتح إعدادات التطبيق: اسمح بالإشعارات واختر "بدون قيود" للبطارية حتى لا يتوقف التحميل',
                    () => openAppSettings(),
                  ),
                _action(
                  Icons.system_update_rounded,
                  'البحث عن تحديث',
                  'الإصدار الحالي ${widget.appVersion}',
                  () async {
                    await widget.onCheckUpdate();
                  },
                ),
                _action(
                  Icons.delete_sweep_rounded,
                  'مسح قائمة المكتملة',
                  'إزالة التحميلات المكتملة من السجل',
                  _clearDone,
                ),
              ]),
              _section('حول البرنامج', [
                const Text('موجة | Mawja',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 4),
                Text('الإصدار ${widget.appVersion}',
                    style: const TextStyle(fontSize: 12, color: Colors.white60)),
                const SizedBox(height: 8),
                const Text('أم مؤمل 92  |  Umm Mu\'ammal 92',
                    style: TextStyle(
                        color: kCyan, fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 4),
                const Text('تم التطوير بواسطة حسين عبد المجيد',
                    style: TextStyle(fontSize: 12.5, color: Colors.white70)),
                const SizedBox(height: 4),
                const Text('© 2026 amulie92 — جميع الحقوق محفوظة',
                    style: TextStyle(fontSize: 11.5, color: Colors.white38)),
                const SizedBox(height: 8),
                _action(
                  Icons.description_rounded,
                  'تراخيص المكتبات',
                  '',
                  () => showLicensePage(
                    context: context,
                    applicationName: 'موجة | Mawja',
                    applicationVersion: widget.appVersion,
                  ),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
