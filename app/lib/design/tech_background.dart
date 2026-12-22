import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'tech_theme.dart';

/// 动态科技背景（全 App 共用，按 [skin] 换色）。
///
/// 四层全部程序化生成，单 CustomPainter 一次成画：
/// 1. 底色纵向渐变 + 三团缓慢漂移的极光光晕；
/// 2. 下半屏透视数据网格（向观察者涌动，「数据流」）；
/// 3. 2–3 条横贯全屏的流光波线（海浪），每条线上有奔跑的光包；
/// 4. 自下而上的微粒（气泡/星尘）。
///
/// 性能：Ticker 手动节流 30fps；RepaintBoundary 隔离；换肤 700ms 渐变。
class TechBackground extends StatefulWidget {
  const TechBackground({
    super.key,
    required this.child,
    this.skin,
    this.intensity = 1,
    this.animate = true,
  });

  final Widget child;

  /// 平台皮肤；null = 全局基底（暗色科技蓝）。
  final PlatformSkin? skin;

  /// 强度 0..1（信息密集页可调低）。
  final double intensity;
  final bool animate;

  static const baseSkin = PlatformSkin(
    id: PlatformId.dsh,
    title: '',
    tagline: '',
    primary: Tech.blue,
    accent: Tech.cyan,
    glow: Tech.blue,
    bgTop: Tech.bg0,
    bgMid: Tech.bg1,
    bgBottom: Tech.bg2,
  );

  @override
  State<TechBackground> createState() => _TechBackgroundState();
}

class _TechBackgroundState extends State<TechBackground>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _clock = _FrameClock();
  Duration _last = Duration.zero;

  PlatformSkin _from = TechBackground.baseSkin;
  PlatformSkin _to = TechBackground.baseSkin;
  double _blend = 1;

  @override
  void initState() {
    super.initState();
    _to = widget.skin ?? TechBackground.baseSkin;
    _from = _to;
    _ticker = createTicker(_tick);
    if (widget.animate) _ticker.start();
  }

  @override
  void didUpdateWidget(TechBackground old) {
    super.didUpdateWidget(old);
    final next = widget.skin ?? TechBackground.baseSkin;
    if (!identical(next, _to)) {
      _from = _skinAt(_blend);
      _to = next;
      _blend = 0;
    }
    if (widget.animate && !_ticker.isActive) {
      _ticker.start();
    } else if (!widget.animate && _ticker.isActive) {
      _ticker.stop();
    }
  }

  PlatformSkin _skinAt(double t) {
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return PlatformSkin(
      id: _to.id,
      title: _to.title,
      tagline: _to.tagline,
      primary: l(_from.primary, _to.primary),
      accent: l(_from.accent, _to.accent),
      glow: l(_from.glow, _to.glow),
      bgTop: l(_from.bgTop, _to.bgTop),
      bgMid: l(_from.bgMid, _to.bgMid),
      bgBottom: l(_from.bgBottom, _to.bgBottom),
    );
  }

  void _tick(Duration elapsed) {
    // 30fps 节流（约 33ms）
    if (elapsed - _last < const Duration(milliseconds: 33)) return;
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (_blend < 1) _blend = (_blend + dt / 0.7).clamp(0.0, 1.0);
    _clock.t += dt;
    _clock.notify();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 复测 #1/#6 根因修复：旧实现把 widget.child 整树放进随帧重建的
    // AnimatedBuilder 里 —— 背景每帧（30fps）都重建整个页面子树，真机上
    // 帧预算被吃光，页面内的 CustomPaint 动画（VCP 粒子/深海背景）看起来
    // 像被冻结。现在只让背景 painter 自己随帧重建；child 完全静态。
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _clock,
          builder: (context, _) => RepaintBoundary(
            child: CustomPaint(
              painter: _TechBackgroundPainter(
                t: _clock.t,
                skin: _skinAt(_blend),
                intensity: widget.intensity,
              ),
            ),
          ),
        ),
        // 扫描线 + 暗角（静态层，不随帧重绘）
        const CustomPaint(painter: _ScanlinePainter()),
        widget.child,
      ],
    );
  }
}

class _FrameClock extends ChangeNotifier {
  double t = 0;
  void notify() => notifyListeners();
}

class _TechBackgroundPainter extends CustomPainter {
  _TechBackgroundPainter({required this.t, required this.skin, required this.intensity});

  final double t;
  final PlatformSkin skin;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    final k = intensity;

    // 1. 底色
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [skin.bgTop, skin.bgMid, skin.bgBottom],
            stops: const [0, 0.55, 1],
          ).createShader(Offset.zero & size));

    // 极光光晕
    final blobs = [
      (skin.primary, 0.26, 0.22, 0.62, 0.9),
      (skin.accent, 0.80, 0.34, 0.50, 1.3),
      (skin.glow, 0.50, 0.92, 0.72, 0.7),
    ];
    for (var i = 0; i < blobs.length; i++) {
      final (c, bx, by, br, sp) = blobs[i];
      final cx = w * (bx + 0.10 * math.sin(t * 0.21 * sp + i * 2.1));
      final cy = h * (by + 0.07 * math.cos(t * 0.17 * sp + i * 1.3));
      canvas.drawCircle(
          Offset(cx, cy),
          w * br,
          Paint()
            ..shader = RadialGradient(colors: [
              c.withValues(alpha: 0.22 * k),
              c.withValues(alpha: 0.0),
            ]).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: w * br)));
    }

    // 2. 透视数据网格（下半屏）
    final horizon = h * 0.56;
    final vp = Offset(w / 2, horizon);
    final gridPaint = Paint()
      ..color = skin.primary.withValues(alpha: 0.16 * k)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    // 纵向汇聚线
    const cols = 14;
    for (var i = 0; i <= cols; i++) {
      final xBottom = w * (i / cols * 2.4 - 0.7);
      canvas.drawLine(vp, Offset(xBottom, h + 4), gridPaint);
    }
    // 横向网格线（向观察者涌动）
    const rows = 13;
    final scroll = (t * 0.10) % 1.0;
    for (var i = 0; i < rows; i++) {
      final z = (i + scroll) / rows;
      final y = horizon + (h - horizon) * math.pow(z, 2.6);
      final a = (0.03 + z * 0.20) * k;
      canvas.drawLine(
          Offset(0, y),
          Offset(w, y),
          Paint()
            ..color = skin.accent.withValues(alpha: a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.6 + z * 1.1);
    }
    // 地平线光带
    canvas.drawRect(
        Rect.fromLTWH(0, horizon - 22, w, 44),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              skin.primary.withValues(alpha: 0),
              skin.primary.withValues(alpha: 0.20 * k),
              skin.primary.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromLTWH(0, horizon - 22, w, 44)));

    // 3. 流光波线（海浪 + 奔跑光包）
    const waves = 3;
    for (var j = 0; j < waves; j++) {
      final base = h * (0.30 + 0.075 * j);
      final amp = h * (0.018 + 0.006 * j);
      final path = Path();
      Offset at(double u) => Offset(
          u * w,
          base +
              math.sin(u * 4 * math.pi + t * 0.6 + j * 1.9) * amp +
              math.sin(u * 9 * math.pi - t * 0.9 + j) * amp * 0.35);
      path.moveTo(at(0).dx, at(0).dy);
      const steps = 48;
      for (var s = 1; s <= steps; s++) {
        final p = at(s / steps);
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..shader = LinearGradient(colors: [
              skin.primary.withValues(alpha: 0.02),
              skin.accent.withValues(alpha: 0.42 * k),
              skin.primary.withValues(alpha: 0.02),
            ]).createShader(Rect.fromLTWH(0, base - amp * 2, w, amp * 4)));
      // 光包
      final u = (t * (0.045 + j * 0.012) + j * 0.37) % 1.0;
      final head = at(u);
      // 光包尾迹
      final tail = Path();
      const trail = 16;
      for (var s = 0; s <= trail; s++) {
        final uu = u - s * 0.006;
        if (uu < 0) break;
        final p = at(uu);
        if (s == 0) {
          tail.moveTo(p.dx, p.dy);
        } else {
          tail.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(
          tail,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2
            ..strokeCap = StrokeCap.round
            ..shader = LinearGradient(colors: [
              Colors.white.withValues(alpha: 0.95 * k),
              skin.accent.withValues(alpha: 0),
            ]).createShader(Rect.fromPoints(head, at(math.max(0, u - 0.1)))));
      canvas.drawCircle(head, 7, Paint()..color = skin.accent.withValues(alpha: 0.22 * k));
      canvas.drawCircle(head, 2.6, Paint()..color = Colors.white.withValues(alpha: 0.95 * k));
    }

    // 4. 微粒
    const n = 34;
    for (var i = 0; i < n; i++) {
      final seed = (i * 0.6180339887) % 1.0;
      final speed = 0.018 + (i % 5) * 0.004;
      final p = (t * speed + seed) % 1.0;
      final px = w * (((i * 0.37 + 0.11) % 1.0)) + math.sin(t * 0.5 + i) * 14;
      final py = h * (1.04 - p * 1.08);
      final a = math.sin(p * math.pi) * 0.55 * k;
      canvas.drawCircle(
          Offset(px, py),
          0.9 + (i % 4) * 0.55,
          Paint()..color = (i.isEven ? skin.accent : Colors.white).withValues(alpha: a));
    }
  }

  @override
  bool shouldRepaint(_TechBackgroundPainter old) => old.t != t || old.intensity != intensity;
}

/// 扫描线 + 暗角（静态层）。
class _ScanlinePainter extends CustomPainter {
  const _ScanlinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    // 暗角
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            center: Alignment.topCenter,
            radius: 1.25,
            colors: [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: 0.34)],
            stops: const [0.45, 1],
          ).createShader(Offset.zero & size));
    // 扫描线
    final paint = Paint()..color = Colors.black.withValues(alpha: 0.045)..strokeWidth = 1;
    for (var y = 0.0; y < size.height; y += 6) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_ScanlinePainter old) => false;
}
