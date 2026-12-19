import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'ocean_tokens.dart';

/// 「数据流 / 海浪」背景 —— 三层栈（docs/phase0/06-ui-theme.md §2）：
/// ① 波浪场（3 层正弦叠加，相位漂移）② 数据流线（贝塞尔发光虚线）③ 雾罩。
///
/// 性能红线：Ticker 手动节流 30fps（34ms）；RepaintBoundary 隔离；
/// 滚动时暂停（外部传 [animating]=false）。
class WaveBackdrop extends StatefulWidget {
  const WaveBackdrop({
    super.key,
    required this.child,
    this.animating = true,
    this.tint,
  });

  final Widget child;
  final bool animating;

  /// 平台色调（可选）——与海浪主色混合，实现「同一海浪体系内的平台区分」。
  final Color? tint;

  @override
  State<WaveBackdrop> createState() => _WaveBackdropState();
}

class _WaveBackdropState extends State<WaveBackdrop>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _time = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  void _tick(Duration elapsed) {
    // 30fps 节流（34ms 间隔，agy-go 实证参数）
    if (elapsed - _last < const Duration(milliseconds: 34)) return;
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (!mounted || !widget.animating) return;
    setState(() => _time += dt);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (top, bottom) = theme.oceanBackground;
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [top, bottom],
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _WavePainter(
                  time: _time,
                  bright: theme.brightness,
                  accent: widget.tint == null
                      ? theme.oceanAccent
                      : Color.lerp(theme.oceanAccent, widget.tint, 0.55)!,
                  accent2: widget.tint == null
                      ? theme.oceanAccent2
                      : Color.lerp(theme.oceanAccent2, widget.tint, 0.55)!,
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(child: widget.child),
      ],
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.time,
    required this.bright,
    required this.accent,
    required this.accent2,
  });

  final double time;
  final Brightness bright;
  final Color accent;
  final Color accent2;

  // dsh-Go 数值：pitch 32dp，amp = pitch × 0.16，steps 24
  static const double _pitch = 32;
  static const double _ampFactor = 0.16;
  static const int _steps = 24;

  @override
  void paint(Canvas canvas, Size size) {
    _paintWaveLayers(canvas, size);
    _paintDataStreamLines(canvas, size);
  }

  void _paintWaveLayers(Canvas canvas, Size size) {
    final baseAlpha = bright == Brightness.light ? 0.10 : 0.14;
    for (var layer = 0; layer < 3; layer++) {
      final amp = _pitch * _ampFactor * (1 + layer * 0.55);
      final phase = time * (0.28 + layer * 0.12) + layer * 1.9;
      final yBase = size.height * (0.62 + layer * 0.14);
      final tint = layer.isEven ? accent : accent2;
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tint.withValues(alpha: baseAlpha * (1 - layer * 0.22)),
            tint.withValues(alpha: 0.02),
          ],
        ).createShader(Offset(0, yBase - amp * 2) & Size(size.width, size.height - yBase + amp * 2))
        ..style = PaintingStyle.fill;

      final path = Path()..moveTo(0, size.height);
      path.lineTo(0, yBase);
      final step = size.width / _steps;
      for (var i = 0; i <= _steps; i++) {
        final x = i * step;
        final t = i / _steps;
        final y = yBase +
            math.sin(t * math.pi * 2.2 + phase) * amp +
            math.sin(t * math.pi * 5.1 + phase * 1.7) * amp * 0.35;
        path.lineTo(x, y);
      }
      path.lineTo(size.width, size.height);
      path.close();
      canvas.drawPath(path, paint);
    }
  }

  /// 数据流线：4 条贝塞尔路径上的发光短划，透明度 0.06-0.14（克制）。
  void _paintDataStreamLines(Canvas canvas, Size size) {
    final dashPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 4; i++) {
      final t = (time * (0.10 + i * 0.035) + i * 0.27) % 1.0;
      final start = Offset(size.width * -0.1, size.height * (0.28 + i * 0.17));
      final control = Offset(size.width * 0.5, size.height * (0.20 + i * 0.19));
      final end = Offset(size.width * 1.1, size.height * (0.34 + i * 0.16));
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
      final metric = path.computeMetrics().first;
      const segLen = 46.0;
      final head = metric.length * t;
      final color = i.isEven ? accent : accent2;
      dashPaint.color = color.withValues(alpha: 0.06 + 0.02 * (i % 3));
      final a = metric.getTangentForOffset((head % metric.length).clamp(0.0, metric.length))!;
      final s = (a.position.dx - segLen).clamp(0.0, metric.length);
      final segEnd = metric.getTangentForOffset(s)!;
      canvas.drawLine(segEnd.position, a.position, dashPaint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.time != time || old.bright != bright;
}
