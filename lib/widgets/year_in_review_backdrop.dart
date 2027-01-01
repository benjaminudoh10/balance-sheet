import 'dart:math' as math;

import 'package:balance_sheet/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Opaque story colors derived from the selected app palette.
Color reviewBackgroundColor(AppPalette palette, int variant) => Color.lerp(
      palette.background,
      variant.isEven ? palette.mint : palette.coral,
      0.10 + (variant % 3) * 0.035,
    )!;

/// Painted decoration stays behind the content and never intercepts gestures.
class YearInReviewBackdrop extends StatefulWidget {
  const YearInReviewBackdrop(
      {super.key, required this.variant, this.active = true});
  final int variant;
  final bool active;

  @override
  State<YearInReviewBackdrop> createState() => _YearInReviewBackdropState();
}

class _YearInReviewBackdropState extends State<YearInReviewBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  );

  void _sync() {
    if (widget.active &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.of(context)) {
      if (!_motion.isAnimating) _motion.repeat();
    } else {
      _motion.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(YearInReviewBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final background = reviewBackgroundColor(p, widget.variant);
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ColoredBox(
          color: background,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _StoryPainter(
                  _motion,
                  widget.variant,
                  Color.lerp(background, p.mint, 0.20)!,
                  Color.lerp(background, p.coral, 0.18)!),
            ),
          ),
        ),
      ),
    );
  }
}

class _StoryPainter extends CustomPainter {
  _StoryPainter(this.motion, this.variant, this.primary, this.secondary)
      : super(repaint: motion);
  final Animation<double> motion;
  final int variant;
  final Color primary;
  final Color secondary;

  @override
  void paint(Canvas canvas, Size size) {
    final t = motion.value;
    final paint = Paint()..color = primary;
    canvas.clipRect(Offset.zero & size);
    switch (variant % 7) {
      case 0: // Snow and stars.
        for (var i = 0; i < 26; i++) {
          final x = ((i * 0.381 + math.sin(t * math.pi * 2 + i) * 0.035) % 1) *
              size.width;
          final y = ((i * 0.173 + t) % 1) * size.height;
          final radius = 2.0 + i % 4;
          paint.strokeWidth = 1.5;
          canvas.drawLine(Offset(x - radius, y), Offset(x + radius, y), paint);
          canvas.drawLine(Offset(x, y - radius), Offset(x, y + radius), paint);
        }
      case 1: // Expanding rings.
        paint.style = PaintingStyle.stroke;
        paint.strokeWidth = 14;
        for (var i = 0; i < 5; i++) {
          canvas.drawCircle(Offset(size.width * 0.9, size.height * 0.72),
              ((t + i / 5) % 1) * size.longestSide, paint);
        }
      case 2: // Drifting circles.
        for (var i = 0; i < 9; i++) {
          paint.color = i.isEven ? primary : secondary;
          canvas.drawCircle(
              Offset((i * 0.31 % 1) * size.width,
                  ((i * 0.19 - t * 0.5) % 1) * size.height),
              20.0 + i * 9,
              paint);
        }
      case 3: // Quiet waves below the monthly chart.
        paint.style = PaintingStyle.stroke;
        paint.strokeWidth = 4;
        for (var i = 0; i < 3; i++) {
          final path = Path();
          for (var x = 0.0; x <= size.width + 8; x += 8) {
            final y = size.height * (0.82 + i * 0.08) +
                math.sin(x / 120 + t * math.pi * 2 + i) * 14;
            if (x == 0) {
              path.moveTo(x, y);
            } else {
              path.lineTo(x, y);
            }
          }
          canvas.drawPath(path, paint);
        }
      case 4: // Orbiting stars.
        final center = Offset(size.width * 0.8, size.height * 0.55);
        for (var i = 0; i < 12; i++) {
          final angle = (i / 12 + t) * math.pi * 2;
          final point =
              center + Offset(math.cos(angle), math.sin(angle)) * (70 + i * 16);
          canvas.save();
          canvas.translate(point.dx, point.dy);
          canvas.rotate(angle);
          canvas.drawRect(const Rect.fromLTWH(-9, -2, 18, 4), paint);
          canvas.drawRect(const Rect.fromLTWH(-2, -9, 4, 18), paint);
          canvas.restore();
        }
      case 5: // Falling confetti.
        for (var i = 0; i < 24; i++) {
          paint.color = i.isEven ? primary : secondary;
          canvas.save();
          canvas.translate(
              (i * 0.618 % 1) * size.width, ((i * 0.13 + t) % 1) * size.height);
          canvas.rotate(t * math.pi * 2 + i);
          canvas.drawRect(const Rect.fromLTWH(-4, -10, 8, 20), paint);
          canvas.restore();
        }
      case 6: // A gently pulsing rhythm along the bottom edge.
        for (var i = 0; i < 12; i++) {
          final pulse = (math.sin(t * math.pi * 2 - i * 0.5) + 1) / 2;
          canvas.drawCircle(
            Offset(size.width * (i + 0.5) / 12, size.height * 0.9 - pulse * 12),
            3 + pulse * 4,
            paint,
          );
        }
    }
  }

  @override
  bool shouldRepaint(_StoryPainter oldDelegate) =>
      oldDelegate.variant != variant ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary ||
      oldDelegate.motion != motion;
}
