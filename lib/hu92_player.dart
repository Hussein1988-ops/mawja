import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:video_player/video_player.dart';
import 'hu92_audio_screen.dart';
import 'ui_kit.dart';

/// عنصر في قائمة التشغيل
class Hu92Item {
  final String path;
  final String title;
  final bool isAudio;
  const Hu92Item({
    required this.path,
    required this.title,
    required this.isAudio,
  });
}

/// Hu92player — المشغّل الداخلي لتطبيق موجة (فيديو + صوت).
/// يقبل قائمة تشغيل، فيصلح لاحقاً أن يتحول لمشغّل مستقل يفتح ملفات الجهاز.
class Hu92Player extends StatefulWidget {
  final List<Hu92Item> items;
  final int index;
  const Hu92Player({super.key, required this.items, this.index = 0});

  static Future<void> open(
    BuildContext context, {
    required List<Hu92Item> items,
    int index = 0,
  }) {
    // الصوت يمرّ عبر خدمة الخلفية (يكمل مع قفل الشاشة)، والفيديو بالمشغل المرئي
    final audio = items.isNotEmpty && items[index].isAudio;
    return Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: !audio,
        builder: (_) => audio
            ? Hu92AudioScreen(items: items, index: index)
            : Hu92Player(items: items, index: index),
      ),
    );
  }

  @override
  State<Hu92Player> createState() => _Hu92PlayerState();
}

class _Hu92PlayerState extends State<Hu92Player>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _speeds = <double>[1.0, 1.25, 1.5, 2.0, 0.75];

  VideoPlayerController? _c;
  late int _i = widget.index.clamp(0, widget.items.length - 1).toInt();
  bool _showControls = true;
  bool _loading = true;
  String? _error;
  double _speed = 1.0;
  bool _advancing = false;
  double? _dragValue; // أثناء سحب شريط التقدم
  Timer? _hideTimer;
  double _width = 360;
  Offset _lastTap = Offset.zero;
  String? _flash; // "+10" أو "-10" عند النقر المزدوج
  Timer? _flashTimer;

  late final AnimationController _eq = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  Hu92Item get _item => widget.items[_i];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    _flashTimer?.cancel();
    _eq.dispose();
    _c?.removeListener(_onTick);
    _c?.dispose();
    SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // الفيديو يتوقف عند مغادرة التطبيق، والصوت يُترك كما هو
    if (state == AppLifecycleState.paused && !_item.isAudio) {
      _c?.pause();
    }
  }

  Future<void> _load() async {
    final old = _c;
    old?.removeListener(_onTick);
    setState(() {
      _loading = true;
      _error = null;
      _advancing = false;
    });
    await old?.dispose();

    try {
      // content:// = ملف مفتوح من تطبيق آخر أو من منتقي الملفات (بدون نسخ)
      final isContent = _item.path.startsWith('content://');
      if (!isContent && !File(_item.path).existsSync()) {
        throw Exception('الملف غير موجود');
      }
      final c = isContent
          ? VideoPlayerController.contentUri(Uri.parse(_item.path))
          : VideoPlayerController.file(File(_item.path));
      _c = c;
      await c.initialize();
      await c.setPlaybackSpeed(_speed);
      c.addListener(_onTick);
      await c.play();
      if (!mounted) return;
      setState(() => _loading = false);
      _applyChrome();
      _armHide();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تشغيل هذا الملف';
      });
    }
  }

  void _applyChrome() {
    if (_item.isAudio) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  void _onTick() {
    final c = _c;
    if (c == null || !mounted) return;
    final v = c.value;
    if (v.hasError && _error == null) {
      setState(() => _error = 'تعذر تشغيل هذا الملف');
      return;
    }
    // الانتقال التلقائي للتالي عند نهاية المقطع
    if (!_advancing &&
        v.isInitialized &&
        v.duration > Duration.zero &&
        v.position >= v.duration - const Duration(milliseconds: 250) &&
        !v.isPlaying) {
      _advancing = true;
      if (_i < widget.items.length - 1) {
        _go(1);
      } else {
        setState(() => _showControls = true);
      }
    }
    if (v.isPlaying && !_eq.isAnimating) {
      _eq.repeat();
    } else if (!v.isPlaying && _eq.isAnimating) {
      _eq.stop();
    }
  }

  void _go(int delta) {
    final n = _i + delta;
    if (n < 0 || n >= widget.items.length) return;
    _i = n;
    _load();
  }

  void _armHide() {
    _hideTimer?.cancel();
    if (_item.isAudio) return; // أدوات الصوت تبقى ظاهرة
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (_c?.value.isPlaying ?? false)) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _armHide();
  }

  void _togglePlay() {
    final c = _c;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      final v = c.value;
      if (v.duration > Duration.zero &&
          v.position >= v.duration - const Duration(milliseconds: 300)) {
        c.seekTo(Duration.zero);
      }
      c.play();
    }
    _armHide();
    setState(() {});
  }

  void _seekBy(int seconds) {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    final dur = c.value.duration;
    var t = c.value.position + Duration(seconds: seconds);
    if (t < Duration.zero) t = Duration.zero;
    if (t > dur) t = dur;
    c.seekTo(t);
    _flashTimer?.cancel();
    setState(() => _flash = seconds > 0 ? '+$seconds' : '$seconds');
    _flashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _flash = null);
    });
    _armHide();
  }

  void _cycleSpeed() {
    final next = _speeds[(_speeds.indexOf(_speed) + 1) % _speeds.length];
    setState(() => _speed = next);
    _c?.setPlaybackSpeed(next);
    _armHide();
  }

  bool _landscape = false;
  void _toggleOrientation() {
    _landscape = !_landscape;
    SystemChrome.setPreferredOrientations(_landscape
        ? const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]
        : const [DeviceOrientation.portraitUp]);
    _armHide();
  }

  String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  // ------------------------------- الواجهة -------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: LayoutBuilder(builder: (context, box) {
          _width = box.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleControls,
            onDoubleTapDown: (d) => _lastTap = d.localPosition,
            onDoubleTap: () => _seekBy(_lastTap.dx < _width / 2 ? -10 : 10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _buildSurface(),
                if (_loading)
                  const Center(child: MawjaLogo(size: 56))
                else if (_error != null)
                  _buildError(),
                if (_flash != null) _buildFlash(),
                if (!_loading && _error == null) _buildControls(),
                if (_error != null || _loading) _buildTopBar(always: true),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _buildSurface() {
    final c = _c;
    if (_error != null || c == null || !c.value.isInitialized) {
      return const SizedBox.expand();
    }
    if (_item.isAudio) return _buildAudioArt();
    return Center(
      child: AspectRatio(
        aspectRatio: c.value.aspectRatio == 0 ? 16 / 9 : c.value.aspectRatio,
        child: VideoPlayer(c),
      ),
    );
  }

  Widget _buildAudioArt() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0E1A2E), kBg],
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const MawjaLogo(size: 120),
          const SizedBox(height: 28),
          SizedBox(
            height: 56,
            width: 150,
            child: AnimatedBuilder(
              animation: _eq,
              builder: (_, __) => CustomPaint(painter: Hu92EqPainter(_eq.value)),
            ),
          ),
          const SizedBox(height: 28),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              _item.title,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 48, color: Colors.amberAccent),
            const SizedBox(height: 12),
            Text(_error ?? '',
                style: const TextStyle(fontSize: 16),
                textAlign: TextAlign.center),
            const SizedBox(height: 6),
            const Text('قد يكون الملف ناقصاً أو بصيغة غير مدعومة.',
                style: TextStyle(color: Colors.white60, fontSize: 13),
                textAlign: TextAlign.center),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: kCyan,
                foregroundColor: Colors.black,
              ),
              onPressed: () => OpenFilex.open(_item.path),
              icon: const Icon(AppIcons.externalLink, size: 18),
              label: const Text('فتح بتطبيق آخر',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFlash() {
    final back = _flash!.startsWith('-');
    return Align(
      alignment: back ? const Alignment(-0.6, 0) : const Alignment(0.6, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Text('${_flash!} ث',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ),
    );
  }

  Widget _buildTopBar({bool always = false}) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: always
              ? null
              : const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_forward_rounded),
                tooltip: 'رجوع',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              Expanded(
                child: Text(
                  _item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text('Hu92player',
                    style: TextStyle(fontSize: 11, color: Colors.white38)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildControls() {
    final c = _c!;
    final hasPrev = _i > 0;
    final hasNext = _i < widget.items.length - 1;

    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: _showControls ? 1 : 0,
          child: IgnorePointer(
            ignoring: !_showControls,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _buildTopBar(),
                // أزرار الوسط
                Center(
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.items.length > 1)
                          _roundBtn(Icons.skip_previous_rounded, 32,
                              hasPrev ? () => _go(-1) : null),
                        _roundBtn(Icons.replay_10_rounded, 34, () => _seekBy(-10)),
                        ValueListenableBuilder<VideoPlayerValue>(
                          valueListenable: c,
                          builder: (_, v, __) => _roundBtn(
                            v.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            54,
                            _togglePlay,
                            filled: true,
                          ),
                        ),
                        _roundBtn(Icons.forward_10_rounded, 34, () => _seekBy(10)),
                        if (widget.items.length > 1)
                          _roundBtn(Icons.skip_next_rounded, 32,
                              hasNext ? () => _go(1) : null),
                      ],
                    ),
                  ),
                ),
                // الشريط السفلي
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(
                    top: false,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(14, 18, 14, 8),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Colors.black87, Colors.transparent],
                        ),
                      ),
                      child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: _buildSeekBar(c),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSeekBar(VideoPlayerController c) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: c,
      builder: (_, v, __) {
        final durMs = math.max(1, v.duration.inMilliseconds);
        final posMs = (_dragValue ?? v.position.inMilliseconds.toDouble())
            .clamp(0, durMs.toDouble())
            .toDouble();
        return Row(
          children: [
            Text(_fmt(Duration(milliseconds: posMs.round())),
                style: const TextStyle(fontSize: 12)),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 7),
                  activeTrackColor: kCyan,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: kCyan,
                  overlayColor: kCyan.withOpacity(0.15),
                ),
                child: Slider(
                  min: 0,
                  max: durMs.toDouble(),
                  value: posMs,
                  onChangeStart: (_) => _hideTimer?.cancel(),
                  onChanged: (x) => setState(() => _dragValue = x),
                  onChangeEnd: (x) {
                    c.seekTo(Duration(milliseconds: x.round()));
                    setState(() => _dragValue = null);
                    _armHide();
                  },
                ),
              ),
            ),
            Text(_fmt(v.duration), style: const TextStyle(fontSize: 12)),
            const SizedBox(width: 6),
            InkWell(
              onTap: _cycleSpeed,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  '${_speed == _speed.roundToDouble() ? _speed.toInt() : _speed}x',
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: kCyan),
                ),
              ),
            ),
            if (!_item.isAudio)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.screen_rotation_rounded, size: 20),
                tooltip: 'تدوير الشاشة',
                onPressed: _toggleOrientation,
              ),
          ],
        );
      },
    );
  }

  Widget _roundBtn(IconData icon, double size, VoidCallback? onTap,
      {bool filled = false}) {
    final enabled = onTap != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Material(
        color: filled ? kCyan : Colors.black45,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(filled ? 12 : 8),
            child: Icon(
              icon,
              size: size,
              color: !enabled
                  ? Colors.white24
                  : (filled ? Colors.black : Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

/// أعمدة متحركة تدل أن الصوت يعمل
class Hu92EqPainter extends CustomPainter {
  final double t;
  Hu92EqPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 9;
    final w = size.width / (bars * 2 - 1);
    final paint = Paint()
      ..color = kCyan
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w;
    for (var i = 0; i < bars; i++) {
      final phase = t * 2 * math.pi + i * 0.7;
      final h = size.height * (0.25 + 0.75 * (0.5 + 0.5 * math.sin(phase)));
      final x = i * w * 2 + w / 2;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant Hu92EqPainter old) => old.t != t;
}
