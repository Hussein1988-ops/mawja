import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'extractor_engine.dart';
import 'yt_dlp_engine.dart';

const MethodChannel _ch = MethodChannel('mawja/ytdlp');

const Color _cyan = Color(0xFF00D2FF);
const Color _bg = Color(0xFF141B2D);


/// تحديث محرك yt-dlp (يُستدعى من اللوحة ومن زر التحديث الرئيسي)
/// يرجع {'ok': bool, 'text': String}
Future<Map<String, dynamic>> updateEngineNow() async {
  try {
    final raw = await _ch
        .invokeMethod<String>('update')
        .timeout(const Duration(seconds: 180));
    final j = jsonDecode(raw ?? '{}');
    if (j is Map && j['error'] != null) {
      return {
        'ok': false,
        'text': 'تعذر تحديث المحرك: ${j['error']}',
      };
    }
    if (j is Map) {
      final status = (j['status'] ?? '').toString();
      final before = (j['before'] ?? '?').toString();
      final after = (j['after'] ?? '?').toString();
      ExtractorEngine.clearCache();
      if (status.contains('DONE')) {
        return {'ok': true, 'text': 'تم تحديث المحرك ✅ ($before ← $after)'};
      }
      if (status.contains('ALREADY')) {
        return {'ok': true, 'text': 'المحرك محدّث بالفعل ✅ ($after)'};
      }
      return {'ok': false, 'text': 'نتيجة تحديث المحرك غير متوقعة: $status'};
    }
    return {'ok': false, 'text': 'رد غير مفهوم من المحرك'};
  } catch (e) {
    return {'ok': false, 'text': 'تعذر تحديث المحرك: $e'};
  }
}

/// لوحة «محرك التحميل وإنستغرام»: تحديث yt-dlp من داخل التطبيق + ربط حساب إنستغرام
Future<void> showEngineSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: _bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _EnginePanel(),
  );
}

class _EnginePanel extends StatefulWidget {
  const _EnginePanel();
  @override
  State<_EnginePanel> createState() => _EnginePanelState();
}

class _EnginePanelState extends State<_EnginePanel>
    with WidgetsBindingObserver {
  String _ver = '...';
  bool _updating = false;
  String? _result;
  bool _resultOk = true;
  bool _ig = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // عند الرجوع من شاشة تسجيل الدخول نحدّث حالة الحساب
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final info = await YtDlpEngine.info();
    final m = RegExp(r'ver=(\S+)').firstMatch(info);
    bool ig = false;
    try {
      ig = (await _ch.invokeMethod<bool>('igStatus')) == true;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _ver = m?.group(1) ?? '؟';
      _ig = ig;
    });
  }

  Future<void> _update() async {
    setState(() {
      _updating = true;
      _result = null;
    });
    final r = await updateEngineNow();
    if (!mounted) return;
    setState(() {
      _updating = false;
      _result = r['text'] as String;
      _resultOk = r['ok'] == true;
    });
    _refresh();
  }

  Future<void> _igLogin() async {
    try {
      await _ch.invokeMethod('igLogin');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _result = 'تعذر فتح شاشة الدخول: $e';
        _resultOk = false;
      });
    }
  }

  Future<void> _igLogout() async {
    try {
      await _ch.invokeMethod('igLogout');
    } catch (_) {}
    ExtractorEngine.clearCache();
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 18),
            const Text('محرك التحميل',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text('نسخة المحرك (yt-dlp): $_ver',
                style: const TextStyle(color: Colors.white60, fontSize: 13)),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: _cyan,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _updating ? null : _update,
              icon: _updating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.black))
                  : const Icon(Icons.system_update_alt_rounded, size: 20),
              label: Text(
                _updating ? 'جاري التحديث...' : 'تحديث المحرك الآن',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            if (_result != null) ...[
              const SizedBox(height: 10),
              Text(
                _result!,
                style: TextStyle(
                  color: _resultOk ? Colors.greenAccent : Colors.amber,
                  fontSize: 13,
                ),
              ),
            ],
            const Divider(height: 34, color: Colors.white12),
            const Text('إنستغرام',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(
              _ig
                  ? 'الحساب مربوط ✅ — تحميل الريلز والمنشورات مفعّل.'
                  : 'إنستغرام يطلب تسجيل دخول لأغلب الفيديوهات. '
                      'سجّل دخولك مرة واحدة (يُفضّل حساب ثانوي).',
              style: const TextStyle(color: Colors.white60, fontSize: 13),
            ),
            const SizedBox(height: 12),
            if (!_ig)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _cyan,
                  side: const BorderSide(color: _cyan),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _igLogin,
                icon: const Icon(Icons.login_rounded, size: 20),
                label: const Text('تسجيل الدخول إلى إنستغرام'),
              )
            else
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.redAccent,
                  side: const BorderSide(color: Colors.redAccent),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _igLogout,
                icon: const Icon(Icons.logout_rounded, size: 20),
                label: const Text('إزالة حساب إنستغرام'),
              ),
          ],
        ),
      ),
    );
  }
}
