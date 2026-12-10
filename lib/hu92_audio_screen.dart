import 'dart:math' as math;
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'hu92_audio.dart';
import 'hu92_player.dart';
import 'ui_kit.dart';

/// شاشة تشغيل الصوت في Hu92player.
/// الخروج منها لا يوقف الصوت: يكمل بالخلفية ويُتحكم به من الإشعار.
class Hu92AudioScreen extends StatefulWidget {
  final List<Hu92Item> items;
  final int index;
  const Hu92AudioScreen({super.key, required this.items, this.index = 0});

  @override
  State<Hu92AudioScreen> createState() => _Hu92AudioScreenState();
}

class _Hu92AudioScreenState extends State<Hu92AudioScreen>
    with SingleTickerProviderStateMixin {
  static const _speeds = <double>[1.0, 1.25, 1.5, 2.0, 0.75];
  Hu92AudioHandler? _h;
  String? _error;
  double _speed = 1.0;
  double? _drag;

  late final AnimationController _eq = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final h = await Hu92Audio.handler();
      final items = widget.items
          .map((e) => MediaItem(
                id: e.path.startsWith('content://')
                    ? e.path
                    : Uri.file(e.path).toString(),
                title: e.title,
                album: 'Hu92player',
              ))
          .toList();
      await h.playQueue(items, widget.index);
      if (!mounted) return;
      setState(() => _h = h);
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر تشغيل الصوت');
    }
  }

  @override
  void dispose() {
    _eq.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final h = _h;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        title: const Text('Hu92player', style: TextStyle(fontSize: 15)),
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : h == null
              ? const Center(child: MawjaLogo(size: 56))
              : _body(h),
    );
  }

  Widget _body(Hu92AudioHandler h) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: StreamBuilder<PlaybackState>(
        stream: h.playbackState,
        builder: (context, snap) {
          final st = snap.data;
          final playing = st?.playing ?? false;
          if (playing && !_eq.isAnimating) _eq.repeat();
          if (!playing && _eq.isAnimating) _eq.stop();
          final failed = st?.processingState == AudioProcessingState.error;

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                const Spacer(),
                const MawjaLogo(size: 120),
                const SizedBox(height: 26),
                SizedBox(
                  height: 56,
                  width: 150,
                  child: AnimatedBuilder(
                    animation: _eq,
                    builder: (_, __) =>
                        CustomPaint(painter: Hu92EqPainter(_eq.value)),
                  ),
                ),
                const SizedBox(height: 22),
                StreamBuilder<MediaItem?>(
                  stream: h.mediaItem,
                  builder: (_, s) => Directionality(
                    textDirection: TextDirection.rtl,
                    child: Text(
                      failed ? 'تعذر تشغيل هذا الملف' : (s.data?.title ?? ''),
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 19, fontWeight: FontWeight.bold, height: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                _seekBar(h),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _btn(Icons.skip_previous_rounded, 34, h.skipToPrevious),
                    _btn(Icons.replay_10_rounded, 32, () {
                      final p = h.playbackState.value.position;
                      h.seek(p - const Duration(seconds: 10) < Duration.zero
                          ? Duration.zero
                          : p - const Duration(seconds: 10));
                    }),
                    _btn(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      52,
                      playing ? h.pause : h.play,
                      filled: true,
                    ),
                    _btn(Icons.forward_10_rounded, 32, () {
                      h.seek(h.playbackState.value.position +
                          const Duration(seconds: 10));
                    }),
                    _btn(Icons.skip_next_rounded, 34, h.skipToNext),
                  ],
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () {
                    final n =
                        _speeds[(_speeds.indexOf(_speed) + 1) % _speeds.length];
                    setState(() => _speed = n);
                    h.setSpeed(n);
                  },
                  child: Text(
                    '${_speed == _speed.roundToDouble() ? _speed.toInt() : _speed}x',
                    style: const TextStyle(
                        color: kCyan, fontWeight: FontWeight.bold),
                  ),
                ),
                const Spacer(),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _seekBar(Hu92AudioHandler h) {
    return StreamBuilder<MediaItem?>(
      stream: h.mediaItem,
      builder: (_, ms) {
        final dur = ms.data?.duration ?? Duration.zero;
        return StreamBuilder<Duration>(
          stream: AudioService.position,
          builder: (_, ps) {
            final durMs = math.max(1, dur.inMilliseconds).toDouble();
            final posMs = (_drag ?? (ps.data?.inMilliseconds ?? 0).toDouble())
                .clamp(0.0, durMs)
                .toDouble();
            return Row(
              children: [
                Text(_fmt(Duration(milliseconds: posMs.round())),
                    style: const TextStyle(fontSize: 12)),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      activeTrackColor: kCyan,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: kCyan,
                    ),
                    child: Slider(
                      min: 0,
                      max: durMs,
                      value: posMs,
                      onChanged: (v) => setState(() => _drag = v),
                      onChangeEnd: (v) {
                        h.seek(Duration(milliseconds: v.round()));
                        setState(() => _drag = null);
                      },
                    ),
                  ),
                ),
                Text(_fmt(dur), style: const TextStyle(fontSize: 12)),
              ],
            );
          },
        );
      },
    );
  }

  Widget _btn(IconData icon, double size, VoidCallback onTap,
      {bool filled = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Material(
        color: filled ? kCyan : kCard,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(filled ? 14 : 9),
            child: Icon(icon,
                size: size, color: filled ? Colors.black : Colors.white),
          ),
        ),
      ),
    );
  }
}
