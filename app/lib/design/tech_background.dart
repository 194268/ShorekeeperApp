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
        // 复测 #5：平台细节层——每个平台自己的背景细节（数据流/墨轨/星云），
        // 不能只换底色。全局基底（skin==null）不画。
        if (widget.skin != null)
          AnimatedBuilder(
            animation: _clock,
            builder: (context, _) => RepaintBoundary(
              child: CustomPaint(
                painter: _PlatformDetailPainter(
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

/// 平台细节层（复测 #5）：背景不能只换底色——每个平台画自己的细节。
///
/// - DSH（宝蓝）：竖列下落的十六进制数据流（矩阵雨式）+ 亮度脉冲的数据块；
/// - ZCode（墨黑白）：漂移的墨轨笔触 + 悬浮代码字符流（{} ; => null）；
/// - AG（星空紫蓝）：星云团 + 闪烁星点 + 偶发流星。
class _PlatformDetailPainter extends CustomPainter {
  _PlatformDetailPainter({
    required this.t,
    required this.skin,
    required this.intensity,
  });

  final double t;
  final PlatformSkin skin;
  final double intensity;

  /// 字形 painter 缓存（painter 每帧重建，缓存挂类级）。
  static final Map<String, TextPainter> _glyphs = {};

  TextPainter _glyph(String ch, double size, Color color) {
    final key = '$ch|${size.round()}|${color.toARGB32()}';
    return _glyphs.putIfAbsent(key, () {
      final tp = TextPainter(
        text: TextSpan(
            text: ch,
            style: TextStyle(
                color: color,
                fontSize: size,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w600)),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp;
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    final k = intensity;
    switch (skin.id) {
      case PlatformId.dsh:
        _paintDataStream(canvas, w, h, k);
      case PlatformId.zcode:
        _paintInkTracks(canvas, w, h, k);
      case PlatformId.ag:
        _paintNebula(canvas, w, h, k);
    }
  }

  // ── DSH：十六进制数据流（竖列下落）── 复测 #3：列数 6→8、亮度提升、
  // 加第二层细字号的「远景流」（双层视差感）。
  void _paintDataStream(Canvas canvas, double w, double h, double k) {
    const glyphs = '0123456789ABCDEF';
    // 近景主列（大字号、亮）
    const cols = 8;
    for (var c = 0; c < cols; c++) {
      final x = w * (0.055 + c * 0.122) + math.sin(t * 0.3 + c * 1.9) * 6;
      final speed = 0.045 + (c % 3) * 0.016;
      final head = ((t * speed + c * 0.41) % 1.4) - 0.2; // 列头归一位置
      const n = 7; // 每列字数
      for (var i = 0; i < n; i++) {
        final u = head - i * 0.045;
        if (u < -0.05 || u > 1.05) continue;
        final y = h * u;
        final fade = (1 - i / n).clamp(0.0, 1.0);
        final ch = glyphs[(c * 7 + i * 3 + ((t * 2).floor() * (c + 1)) ~/ 2) % 16];
        final alpha = 0.44 * fade * k;
        _glyph(ch, 12, Tech.cyan.withValues(alpha: alpha))
            .paint(canvas, Offset(x, y));
      }
      // 列头亮块
      if (head > 0 && head < 1) {
        canvas.drawRect(
            Rect.fromLTWH(x - 1, h * head - 3, 11, 3),
            Paint()..color = Colors.white.withValues(alpha: 0.7 * k));
      }
    }
    // 远景细列（小字号、慢速、更淡 → 双层纵深）
    for (var c = 0; c < 6; c++) {
      final x = w * (0.12 + c * 0.15) + math.sin(t * 0.2 + c * 2.6) * 10;
      final head = ((t * (0.03 + c * 0.008) + c * 0.63) % 1.3) - 0.15;
      for (var i = 0; i < 5; i++) {
        final u = head - i * 0.05;
        if (u < -0.05 || u > 1.05) continue;
        final ch = glyphs[(c * 5 + i * 7 + ((t * 1.3).floor() * 3) ~/ 2) % 16];
        _glyph(ch, 8, Tech.cyan.withValues(alpha: 0.20 * (1 - i / 5) * k))
            .paint(canvas, Offset(x, h * u));
      }
    }
  }

  // ── ZCode：墨轨笔触 + 代码字符流 ── 复测 #3：墨轨 4→6 条更宽更可见，
  // 字符流 10→16 枚、亮度 0.16→0.26，加一条横向扫描亮线（打字机滚轴）。
  void _paintInkTracks(Canvas canvas, double w, double h, double k) {
    // 墨轨：宽幅竖向淡墨笔触（灰阶，缓慢漂移）
    for (var i = 0; i < 6; i++) {
      final x = w * (0.08 + i * 0.17) + math.sin(t * 0.12 + i * 2.3) * 14;
      final sway = math.sin(t * 0.2 + i * 1.4) * 12;
      final path = Path()
        ..moveTo(x, -20);
      for (var s = 0; s <= 8; s++) {
        final yy = h * (s / 8) * 1.1 - 10;
        path.quadraticBezierTo(
            x + sway * math.sin(s * 1.7 + i), yy - h * 0.06, x + sway * 0.4, yy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 18 - i * 2
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 11)
            ..color = Colors.white.withValues(alpha: (0.05 + 0.015 * i) * k));
    }
    // 代码字符流：缓慢上浮的代码符号
    const tokens = ['{', '}', ';', '=>', '()', 'null', 'if', '::', '<>', 'async', 'fn', '=>', '[]', 'await', 'class', 'true'];
    for (var i = 0; i < tokens.length; i++) {
      final speed = 0.012 + (i % 4) * 0.004;
      final p = (t * speed + i * 0.37) % 1.15;
      final x = w * (((i * 0.157 + 0.05) % 1.0)) + math.sin(t * 0.3 + i * 2.2) * 10;
      final y = h * (1.1 - p);
      final a = math.sin((p / 1.15) * math.pi) * 0.26 * k;
      _glyph(tokens[i], 12, Colors.white.withValues(alpha: a))
          .paint(canvas, Offset(x, y));
    }
    // 打字机滚轴：一条缓慢横移的亮线（终端正在书写的隐喻）
    final scanY = h * 0.32 + math.sin(t * 0.15) * h * 0.04;
    final sx = (math.sin(t * 0.09) * 0.5 + 0.5) * (w - 160);
    canvas.drawLine(
        Offset(sx, scanY),
        Offset(sx + 130, scanY),
        Paint()
          ..strokeWidth = 1.1
          ..shader = LinearGradient(colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.30 * k),
            Colors.white.withValues(alpha: 0),
          ]).createShader(Rect.fromLTWH(sx, scanY - 1, 130, 2)));
  }

  // ── AG：星云 + 星点 + 流光 + 流星 ── 复测 #3：星云 3→5 团、透明度
  // 0.10→0.20；星点 34→64 且亮星比例提高；新增两条对流「星云丝带」（流光）；
  // 流星 1 颗/7s → 2 颗错拍（约 3.5s 一颗）。
  void _paintNebula(Canvas canvas, double w, double h, double k) {
    // 星云团（紫蓝大团雾）
    const nebColors = [Color(0xFF8B7CFF), Color(0xFF5A6DFF), Color(0xFFB48BFF)];
    for (var i = 0; i < 5; i++) {
      final cx = w * (0.16 + 0.17 * i) + math.sin(t * 0.05 + i * 2.0) * 26;
      final cy = h * (0.20 + 0.17 * ((i * 1.7) % 1.0)) +
          math.cos(t * 0.07 + i) * 18;
      final r = w * (0.24 + 0.07 * (i % 3));
      canvas.drawCircle(
          Offset(cx, cy),
          r,
          Paint()
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 30)
            ..shader = RadialGradient(colors: [
              nebColors[i % 3].withValues(alpha: 0.20 * k),
              nebColors[i % 3].withValues(alpha: 0),
            ]).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r)));
    }
    // 星云丝带（对流光带：两条相位错开的斜向光弧，缓慢漂移）
    for (var i = 0; i < 2; i++) {
      final baseY = h * (0.38 + i * 0.30);
      final amp = h * 0.05;
      final path = Path();
      Offset at(double u) => Offset(u * w,
          baseY + math.sin(u * 3.1 * math.pi + t * (0.35 + i * 0.2) + i * 2.2) * amp);
      path.moveTo(at(0).dx, at(0).dy);
      for (var s = 1; s <= 40; s++) {
        final p = at(s / 40);
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 16 - i * 6
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14)
            ..shader = LinearGradient(colors: [
              nebColors[i].withValues(alpha: 0),
              nebColors[i + 1].withValues(alpha: 0.16 * k),
              nebColors[i].withValues(alpha: 0),
            ]).createShader(Rect.fromLTWH(0, baseY - amp * 3, w, amp * 6)));
    }
    // 星点（四芒闪烁）：远层小星 + 近层亮星
    for (var i = 0; i < 64; i++) {
      final sx = w * ((i * 0.6180339887) % 1.0);
      final sy = h * ((i * 0.3819660113) % 1.0);
      final tw = math.sin(t * (1.1 + (i % 5) * 0.35) + i * 2.1);
      final a = (0.22 + 0.62 * (tw * 0.5 + 0.5)) * k * (i.isEven ? 1.0 : 0.6);
      final r = i.isEven ? (0.9 + (i % 3) * 0.7) : 0.6;
      canvas.drawCircle(Offset(sx, sy), r,
          Paint()..color = Colors.white.withValues(alpha: a));
      if (tw > 0.78) {
        // 亮星四芒
        canvas.drawLine(
            Offset(sx - r * 4, sy), Offset(sx + r * 4, sy),
            Paint()..color = Colors.white.withValues(alpha: a * 0.7));
        canvas.drawLine(
            Offset(sx, sy - r * 4), Offset(sx, sy + r * 4),
            Paint()..color = Colors.white.withValues(alpha: a * 0.7));
      }
    }
    // 流星（两颗错拍：周期 7s，第二颗相位 +3.5s）
    for (var m = 0; m < 2; m++) {
      final u = ((t + m * 3.5) % 7.0) / 7.0;
      if (u >= 0.16) continue;
      final p = u / 0.16;
      final mx = w * (0.12 + 0.76 * p);
      final my = h * (0.08 + 0.34 * p) + m * h * 0.16;
      final tail = Offset(-w * 0.09, -h * 0.055);
      canvas.drawLine(
          Offset(mx, my),
          Offset(mx + tail.dx, my + tail.dy),
          Paint()
            ..strokeWidth = 1.7
            ..strokeCap = StrokeCap.round
            ..shader = LinearGradient(colors: [
              Colors.white.withValues(alpha: 0.9 * k * math.sin(p * math.pi)),
              nebColors[m].withValues(alpha: 0),
            ]).createShader(Rect.fromPoints(Offset(mx, my), Offset(mx + tail.dx, my + tail.dy))));
    }
  }

  @override
  bool shouldRepaint(_PlatformDetailPainter old) =>
      old.t != t || old.intensity != intensity || old.skin != skin;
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
