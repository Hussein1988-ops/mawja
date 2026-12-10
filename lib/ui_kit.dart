import 'dart:math' as math;
import 'package:flutter/material.dart';

// ألوان التطبيق
const Color kCyan = Color(0xFF00D2FF);
const Color kBlue = Color(0xFF3A7BD5);
const Color kBg = Color(0xFF0B0F19);
const Color kCard = Color(0xFF151C2C);

/// شعار موجة: مربع متدرج + سهم تحميل + موجتين متحركتين
class MawjaLogo extends StatefulWidget {
  final double size;
  final bool animate;
  const MawjaLogo({super.key, this.size = 44, this.animate = true});

  @override
  State<MawjaLogo> createState() => _MawjaLogoState();
}

class _MawjaLogoState extends State<MawjaLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(
          painter: _LogoPainter(_c.value * 2 * math.pi),
        ),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  final double phase;
  _LogoPainter(this.phase);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final rect = Rect.fromLTWH(0, 0, w, w);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(w * 0.26));

    final bg = Paint()
      ..shader = const LinearGradient(
        colors: [kCyan, kBlue],
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
      ).createShader(rect);
    canvas.drawRRect(rrect, bg);

    final line = Paint()
      ..color = const Color.fromRGBO(255, 255, 255, 1)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = w * 0.082;

    final cx = w / 2;
    canvas.drawLine(Offset(cx, w * 0.17), Offset(cx, w * 0.44), line);
    final head = Path()
      ..moveTo(cx - w * 0.16, w * 0.31)
      ..lineTo(cx, w * 0.47)
      ..lineTo(cx + w * 0.16, w * 0.31);
    canvas.drawPath(head, line);

    void wave(double y0, double alpha, double ph) {
      final p = Path();
      final x0 = w * 0.21;
      final x1 = w * 0.79;
      const n = 60;
      for (int i = 0; i <= n; i++) {
        final t = i / n;
        final x = x0 + (x1 - x0) * t;
        final y = y0 + math.sin(t * 2 * math.pi * 1.5 + ph) * w * 0.034;
        if (i == 0) {
          p.moveTo(x, y);
        } else {
          p.lineTo(x, y);
        }
      }
      final paint = Paint()
        ..color = Color.fromRGBO(255, 255, 255, alpha)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = w * 0.066;
      canvas.drawPath(p, paint);
    }

    wave(w * 0.67, 1.0, phase);
    wave(w * 0.82, 0.6, phase + 0.9);
  }

  @override
  bool shouldRepaint(covariant _LogoPainter old) => old.phase != phase;
}

/// خلفية موجات متحركة بأسفل الشاشة
class WavesBackground extends StatefulWidget {
  const WavesBackground({super.key});

  @override
  State<WavesBackground> createState() => _WavesBackgroundState();
}

class _WavesBackgroundState extends State<WavesBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 10),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(
            size: Size.infinite,
            painter: _WavesPainter(_c.value),
          ),
        ),
      ),
    );
  }
}

class _WavesPainter extends CustomPainter {
  final double t;
  _WavesPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    for (int i = 0; i < 3; i++) {
      final path = Path();
      final baseY = size.height * (0.88 + i * 0.04);
      final amp = 9.0 + i * 4;
      final dir = i.isEven ? 1.0 : -1.0;
      path.moveTo(0, size.height);
      path.lineTo(0, baseY);
      for (double x = 0; x <= size.width; x += 6) {
        final y = baseY +
            math.sin((x / size.width) * 2 * math.pi * (1.1 + 0.3 * i) +
                    t * 2 * math.pi * dir) *
                amp;
        path.lineTo(x, y);
      }
      path.lineTo(size.width, size.height);
      path.close();
      canvas.drawPath(
        path,
        Paint()..color = Color.fromRGBO(0, 210, 255, 0.05 + 0.035 * i),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WavesPainter old) => old.t != t;
}

/// ظهور تدريجي مع انزلاق للأعلى (index يؤخّر العناصر الأخيرة)
class FadeSlideIn extends StatelessWidget {
  final Widget child;
  final int index;
  const FadeSlideIn({super.key, required this.child, this.index = 0});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 380 + index * 80),
      curve: Curves.easeOutCubic,
      builder: (context, v, c) {
        return Opacity(
          opacity: v.clamp(0.0, 1.0).toDouble(),
          child: Transform.translate(
            offset: Offset(0, 22 * (1 - v)),
            child: c,
          ),
        );
      },
      child: child,
    );
  }
}

/// نبض (تكبير وتصغير بسيط)
class PulseWidget extends StatefulWidget {
  final Widget child;
  const PulseWidget({super.key, required this.child});

  @override
  State<PulseWidget> createState() => _PulseWidgetState();
}

class _PulseWidgetState extends State<PulseWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  late final Animation<double> _scale = Tween<double>(begin: 0.92, end: 1.08)
      .animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(scale: _scale, child: widget.child);
  }
}

/// طفو (حركة صعود ونزول هادئة)
class BobbingWidget extends StatefulWidget {
  final Widget child;
  const BobbingWidget({super.key, required this.child});

  @override
  State<BobbingWidget> createState() => _BobbingWidgetState();
}

class _BobbingWidgetState extends State<BobbingWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final v = Curves.easeInOut.transform(_c.value);
        return Transform.translate(offset: Offset(0, -10 * v), child: child);
      },
      child: widget.child,
    );
  }
}

/// أيقونات التطبيق (Material) — بديل مكتبة lucide_icons التي لا تعمل مع فلاتر الحديث
class AppIcons {
  static const IconData arrowLeftCircle = Icons.arrow_circle_left_rounded;
  static const IconData download = Icons.download_rounded;
  static const IconData downloadCloud = Icons.cloud_download_rounded;
  static const IconData externalLink = Icons.open_in_new_rounded;
  static const IconData film = Icons.movie_rounded;
  static const IconData image = Icons.image_rounded;
  static const IconData link = Icons.link_rounded;
  static const IconData music = Icons.music_note_rounded;
  static const IconData refreshCw = Icons.refresh_rounded;
  static const IconData share2 = Icons.share_rounded;
  static const IconData smartphone = Icons.smartphone_rounded;
  static const IconData sparkles = Icons.auto_awesome_rounded;
  static const IconData tv = Icons.tv_rounded;
  static const IconData video = Icons.videocam_rounded;
}
