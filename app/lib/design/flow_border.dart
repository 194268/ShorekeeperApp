import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

// ═══════════════════════════════════════════════════════════════════════════
// 复测 #4：全平台对话内容框的动态边框 —— 流动渐变描边 + 柔光晕。
//
// 结构：
// - [TechFlowClock]：shell 级共享帧时钟（30fps 节流，ChangeNotifier）。
//   一个页面只跑一个 ticker，N 个气泡边框都听它，不为每个气泡开控制器。
// - [TechFlowBorder]：包住任意气泡/卡片，绘制旋转 SweepGradient 描边
//   （「流动边框」）+ 同步旋转的外发光（「光晕」）。
// ═══════════════════════════════════════════════════════════════════════════

class TechFlowClock extends StatefulWidget {
  const TechFlowClock({super.key, required this.child});

  final Widget child;

  static Listenable? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FlowClockScope>()?.clock;

  @override
  State<TechFlowClock> createState() => _TechFlowClockState();
}

class _TechFlowClockState extends State<TechFlowClock> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _FlowClock clock = _FlowClock();
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    if (elapsed - _last < const Duration(milliseconds: 33)) return;
    _last = elapsed;
    clock.tick();
  }

  @override
  void dispose() {
    _ticker.dispose();
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _FlowClockScope(clock: clock, child: widget.child);
  }
}

class _FlowClockScope extends InheritedWidget {
  const _FlowClockScope({required this.clock, required super.child});

  final Listenable clock;

  @override
  bool updateShouldNotify(_FlowClockScope oldWidget) => false;
}

/// 帧时钟（notifyListeners 受保护 → 包一层公开口）。
class _FlowClock extends ChangeNotifier {
  void tick() => notifyListeners();
}

/// 流动渐变描边 + 光晕（复测 #4）。
///
/// [intensity] 0..1 控制描边亮度（用户气泡/助手气泡可不同强度）。
class TechFlowBorder extends StatelessWidget {
  const TechFlowBorder({
    super.key,
    required this.child,
    required this.color,
    this.radius = 16,
    this.intensity = 0.8,
    this.strokeWidth = 1.6,
    this.glow = true,
  });

  final Widget child;
  final Color color;
  final double radius;
  final double intensity;
  final double strokeWidth;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final clock = TechFlowClock.maybeOf(context);
    return clock == null
        ? CustomPaint(
            foregroundPainter: _painterAt(0),
            child: child,
          )
        : AnimatedBuilder(
            animation: clock,
            builder: (context, _) => CustomPaint(
              foregroundPainter: _painterAt(
                  DateTime.now().millisecondsSinceEpoch / 1000.0),
              child: child,
            ),
          );
  }

  _FlowBorderPainter _painterAt(double t) => _FlowBorderPainter(
        color: color,
        radius: radius,
        intensity: intensity,
        strokeWidth: strokeWidth,
        glow: glow,
        t: t,
      );
}

class _FlowBorderPainter extends CustomPainter {
  _FlowBorderPainter({
    required this.color,
    required this.radius,
    required this.intensity,
    required this.strokeWidth,
    required this.glow,
    required this.t,
  });

  final Color color;
  final double radius;
  final double intensity;
  final double strokeWidth;
  final bool glow;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // 描边内缩：不遮挡 child 的原生边框，在其外侧 0.5px 处描
    final inset = -0.5;
    final rect = Rect.fromLTWH(inset, inset,
        size.width - inset * 2, size.height - inset * 2);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius + 0.5));
    final tau = math.pi * 2;

    // 1. 外发光（同步旋转的两团光弧）
    if (glow) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
          ..shader = SweepGradient(
            startAngle: 0,
            endAngle: tau,
            transform: GradientRotation(-t * 0.9),
            colors: [
              color.withValues(alpha: 0),
              color.withValues(alpha: 0.30 * intensity),
              color.withValues(alpha: 0),
              color.withValues(alpha: 0.16 * intensity),
              color.withValues(alpha: 0),
            ],
            stops: const [0, 0.14, 0.3, 0.62, 1],
          ).createShader(rect),
      );
    }

    // 2. 流动描边（主光弧 + 副弧，方向相反）
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: tau,
          transform: GradientRotation(t * 1.35),
          colors: [
            color.withValues(alpha: 0.10),
            color.withValues(alpha: 0.85 * intensity),
            Colors.white.withValues(alpha: 0.55 * intensity),
            color.withValues(alpha: 0.30 * intensity),
            color.withValues(alpha: 0.10),
          ],
          stops: const [0, 0.2, 0.26, 0.55, 1],
        ).createShader(rect),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth * 0.7
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: tau,
          transform: GradientRotation(-t * 0.7 + 2.2),
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.28 * intensity),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0, 0.1, 0.25],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_FlowBorderPainter old) =>
      old.t != t ||
      old.color != color ||
      old.radius != radius ||
      old.intensity != intensity ||
      old.glow != glow;
}
