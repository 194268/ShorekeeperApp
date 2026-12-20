import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 平台吉祥物 —— 三个社区拟人形象的 Q 版半身像（矢量重绘，不打包任何原图）。
///
/// 几何与色板逐层对照 docs/phase0/11 §3（画布 100×100，只保住识别锚点）：
/// - [whale]   DSH「蓝色大肥鱼」= DeepSeek 娘：鲸鳍耳 + 呆毛 + 女仆头饰 + 围裙鲸徽 + 大鲸尾。
/// - [catfox]  ZCode「黑猫狐狸娘」= 黑狐娘（皮肤 B）：阔耳狐耳 + 额头绣 Z 眼罩 + 铃铛 + 黑狐尾 + Z 书册。
/// - [hachimi] Antigravity「哈基米」= Gemini 娘：粉内耳猫耳 + 四角星发饰 + 一红一金异色瞳 + 蓝紫渐变发。
///
/// 动效（§3.0）：呼吸 = 整体 1.00→1.015（3s 正弦）；眨眼两次/周期；尾/呆毛/星芒各自摆动。
enum Mascot { whale, catfox, hachimi }

/// 吉祥物视图：正方形画布 + 待机动画。
class MascotView extends StatefulWidget {
  const MascotView({
    super.key,
    required this.mascot,
    this.size = 96,
    this.animate = true,
    this.primary = const Color(0xFF2F7BFF),
    this.accent = const Color(0xFF4FD8FF),
    this.headOnly = false,
  });

  final Mascot mascot;
  final double size;
  final bool animate;

  /// 主色/点缀色（小尺寸时用于底光）。
  final Color primary;
  final Color accent;

  /// 只画头部特写（顶栏头像用）。
  final bool headOnly;

  @override
  State<MascotView> createState() => _MascotViewState();
}

class _MascotViewState extends State<MascotView> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(seconds: 4));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat();
  }

  @override
  void didUpdateWidget(MascotView old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_c.isAnimating) {
      _c.repeat();
    } else if (!widget.animate && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.size,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: MascotPainter(
            mascot: widget.mascot,
            t: _c.value,
            primary: widget.primary,
            accent: widget.accent,
            headOnly: widget.headOnly,
            repaint: _c,
          ),
        ),
      ),
    );
  }
}

class MascotPainter extends CustomPainter {
  MascotPainter({
    required this.mascot,
    required this.t,
    required this.primary,
    required this.accent,
    this.headOnly = false,
    Listenable? repaint,
  }) : super(repaint: repaint);

  final Mascot mascot;

  /// 动画相位 0..1 循环。
  final double t;
  final Color primary;
  final Color accent;
  final bool headOnly;

  static const double _tau = math.pi * 2;
  static const Rect _unit = Rect.fromLTWH(0, 0, 100, 100);

  @override
  void paint(Canvas canvas, Size size) {
    const s = 100.0;
    canvas.save();
    canvas.scale(size.shortestSide / s);
    if (headOnly) {
      // 头部特写：把 (20,0)-(76,56) 放大到满幅
      const r = 56.0;
      canvas.translate(-20 * s / r, 0);
      canvas.scale(s / r);
    }
    // 呼吸（绕底边中心）
    final breathe = 1 + 0.015 * math.sin(t * _tau);
    canvas.translate(50, 100);
    canvas.scale(breathe);
    canvas.translate(-50, -100);
    switch (mascot) {
      case Mascot.whale:
        _whale(canvas);
      case Mascot.catfox:
        _catfox(canvas);
      case Mascot.hachimi:
        _hachimi(canvas);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(MascotPainter old) =>
      old.t != t || old.mascot != mascot || old.headOnly != headOnly;

  // ────────────────────────────── 工具 ──────────────────────────────

  static Paint _fill(Color c) {
    final p = Paint()..color = c;
    p.isAntiAlias = true;
    return p;
  }

  static Paint _stroke(Color c, double w) {
    final p = Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    p.isAntiAlias = true;
    return p;
  }

  static Paint _vGrad(List<Color> colors, {List<double>? stops, Alignment begin = Alignment.topCenter, Alignment end = Alignment.bottomCenter}) {
    final p = Paint()
      ..shader = LinearGradient(begin: begin, end: end, colors: colors, stops: stops).createShader(_unit);
    p.isAntiAlias = true;
    return p;
  }

  static Path _poly(List<Offset> pts) {
    final p = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      p.lineTo(pts[i].dx, pts[i].dy);
    }
    return p..close();
  }

  static Path _smooth(List<Offset> pts) {
    final n = pts.length;
    final path = Path();
    final m0 = (pts[n - 1] + pts[0]) / 2;
    path.moveTo(m0.dx, m0.dy);
    for (var i = 0; i < n; i++) {
      final cur = pts[i];
      final nxt = pts[(i + 1) % n];
      final mid = (cur + nxt) / 2;
      path.quadraticBezierTo(cur.dx, cur.dy, mid.dx, mid.dy);
    }
    return path..close();
  }

  /// 四角星（四边内凹；控制点 = 中心 + k × 边中点向量）。
  static Path _star4(Offset c, double r, {double k = 0.3}) {
    final tips = [c + const Offset(0, -1) * r, c + const Offset(1, 0) * r, c + const Offset(0, 1) * r, c + const Offset(-1, 0) * r];
    final path = Path()..moveTo(tips[0].dx, tips[0].dy);
    for (var i = 0; i < 4; i++) {
      final a = tips[i];
      final b = tips[(i + 1) % 4];
      final mid = (a + b) / 2;
      final ctrl = Offset(c.dx + (mid.dx - c.dx) * k * 2, c.dy + (mid.dy - c.dy) * k * 2);
      path.quadraticBezierTo(ctrl.dx, ctrl.dy, b.dx, b.dy);
    }
    return path..close();
  }

  /// 左右镜像绘制（关于 x=50）。
  static void _mirror(Canvas c, void Function() draw) {
    c.save();
    c.translate(100, 0);
    c.scale(-1, 1);
    draw();
    c.restore();
  }

  static void _rotate(Canvas c, Offset pivot, double angle, void Function() draw) {
    c.save();
    c.translate(pivot.dx, pivot.dy);
    c.rotate(angle);
    c.translate(-pivot.dx, -pivot.dy);
    draw();
    c.restore();
  }

  /// 「Z」字形（笔画线）。
  static void _zGlyph(Canvas c, Offset o, double h, Color color, {double? w}) {
    final hw = h * 0.62;
    final path = Path()
      ..moveTo(o.dx - hw, o.dy - h / 2)
      ..lineTo(o.dx + hw, o.dy - h / 2)
      ..lineTo(o.dx - hw, o.dy + h / 2)
      ..lineTo(o.dx + hw, o.dy + h / 2);
    c.drawPath(path, _stroke(color, w ?? h * 0.2));
  }

  /// 眨眼闭合度 0(睁)→1(闭)，每周期两次。
  static double _blink(double t) {
    const phases = [(0.30, 0.05), (0.74, 0.045)];
    for (final (start, len) in phases) {
      final b = t - start;
      if (b >= 0 && b < len) return math.sin(b / len * math.pi);
    }
    return 0;
  }

  /// 局部抽动（耳朵）：相位 [start, start+len] 内一次脉冲。
  static double _twitch(double t, double start, double len) {
    final b = t - start;
    if (b < 0 || b >= len) return 0;
    return math.sin(b / len * math.pi);
  }

  static void _eye(
    Canvas c,
    Offset o, {
    required double rx,
    required double ry,
    required Color top,
    required Color bottom,
    required Color ring,
    required Color pupil,
    required Color lash,
    double closed = 0,
  }) {
    if (closed > 0.65) {
      c.drawArc(Rect.fromCenter(center: o + const Offset(0, 1.5), width: rx * 2, height: ry * 1.2), 0.12 * math.pi, 0.76 * math.pi,
          false, _stroke(lash, 1.3));
      return;
    }
    final h = 1 - closed * 0.72;
    final white = Rect.fromCenter(center: o, width: rx * 2, height: ry * 2 * h);
    c.drawOval(white, _fill(const Color(0xFFFFFFFF)));
    c.save();
    c.clipPath(Path()..addOval(white));
    final irect = Rect.fromCenter(center: o + Offset(0, ry * 0.14 * h), width: rx * 1.78, height: ry * 1.9 * h);
    final ip = Paint()
      ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, bottom]).createShader(irect);
    ip.isAntiAlias = true;
    c.drawOval(irect, ip);
    c.drawArc(irect, math.pi * 1.08, math.pi * 0.84, false, _stroke(ring, 1.0));
    c.drawOval(Rect.fromCenter(center: o + Offset(0, ry * 0.2 * h), width: rx * 0.82, height: ry * 1.12 * h), _fill(pupil));
    c.restore();
    c.drawCircle(o + Offset(-rx * 0.34, -ry * 0.44 * h), 1.35, _fill(const Color(0xFFE8F6FF)));
    c.drawCircle(o + Offset(rx * 0.4, ry * 0.5 * h), 0.75, _fill(const Color(0xCCFFFFFF)));
    // 上睫线
    c.drawArc(Rect.fromCenter(center: o, width: rx * 2.06, height: ry * 2 * h), math.pi * 1.04, math.pi * 0.92, false, _stroke(lash, 1.5));
  }

  static void _face(Canvas c, {Color skin = const Color(0xFFFBE6DE), Color line = const Color(0xFFC98F86)}) {
    final face = Path()
      ..moveTo(35.5, 37)
      ..cubicTo(35.5, 22, 64.5, 22, 64.5, 37)
      ..cubicTo(64.5, 46, 59.5, 53, 50, 54.5)
      ..cubicTo(40.5, 53, 35.5, 46, 35.5, 37)
      ..close();
    c.drawPath(face, _fill(skin));
    c.drawPath(face, _stroke(line, 1.0));
  }

  static void _blush(Canvas c, {Color color = const Color(0xFFF7B8B8), double alpha = 0.55}) {
    final p = _fill(color.withValues(alpha: alpha));
    c.drawOval(Rect.fromCenter(center: const Offset(38.2, 45.6), width: 6, height: 3.2), p);
    c.drawOval(Rect.fromCenter(center: const Offset(61.8, 45.6), width: 6, height: 3.2), p);
  }

  /// 开口笑 + 小虎牙。
  static void _openSmile(Canvas c, {Color mouth = const Color(0xFFD9556A), Color tongue = const Color(0xFFF08A98)}) {
    final m = Path()
      ..moveTo(46, 47.6)
      ..quadraticBezierTo(50, 49.2, 54, 47.6)
      ..quadraticBezierTo(53.2, 51.6, 50, 51.6)
      ..quadraticBezierTo(46.8, 51.6, 46, 47.6)
      ..close();
    c.drawPath(m, _fill(mouth));
    c.drawOval(Rect.fromCenter(center: const Offset(50, 50.6), width: 4.4, height: 1.9), _fill(tongue));
    final fang = Path()
      ..moveTo(52.3, 47.7)
      ..lineTo(53.6, 47.8)
      ..lineTo(53.1, 49.1)
      ..close();
    c.drawPath(fang, _fill(const Color(0xFFFFFFFF)));
  }

  /// 浅笑（右端上扬）+ 小虎牙。
  static void _softSmile(Canvas c, Color color, {Offset left = const Offset(46.5, 47.6), Offset right = const Offset(53.5, 47.1), bool fang = true}) {
    c.drawPath(
        Path()
          ..moveTo(left.dx, left.dy)
          ..quadraticBezierTo((left.dx + right.dx) / 2, left.dy + 2.0, right.dx, right.dy),
        _stroke(color, 1.0));
    if (fang) {
      final f = Path()
        ..moveTo(right.dx - 1.6, right.dy + 0.2)
        ..lineTo(right.dx - 0.4, right.dy + 0.3)
        ..lineTo(right.dx - 1.0, right.dy + 1.5)
        ..close();
      c.drawPath(f, _fill(const Color(0xFFFFFFFF)));
    }
  }

  // ─────────────────────── DSH · 蓝色大肥鱼（鲸鱼娘） ───────────────────────

  void _whale(Canvas canvas) {
    final t = this.t;
    final sway = math.sin(t * _tau);
    final blink = _blink(t);
    const line = Color(0xFF1F2A55);

    // L1 鲸尾（右后）
    _rotate(canvas, const Offset(80, 62), sway * 0.10, () {
      final tail = Path()
        ..moveTo(74, 52)
        ..quadraticBezierTo(70, 36, 80, 24)
        ..quadraticBezierTo(84, 30, 88, 34)
        ..quadraticBezierTo(93, 28, 99, 20)
        ..quadraticBezierTo(101, 40, 93, 58)
        ..quadraticBezierTo(90, 68, 82, 72)
        ..quadraticBezierTo(76, 64, 74, 52)
        ..close();
      canvas.drawPath(tail, _vGrad(const [Color(0xFF2A3166), Color(0xFF4A5AA8)]));
      canvas.drawPath(tail, _stroke(line, 1.2));
    });

    // L2 后发（蓝色长卷发）
    final back = _smooth(const [
      Offset(27, 22), Offset(38, 11), Offset(50, 10), Offset(62, 11), Offset(73, 22),
      Offset(84, 44), Offset(80, 70), Offset(90, 92),
      Offset(74, 88), Offset(62, 96), Offset(50, 88), Offset(38, 96), Offset(26, 88),
      Offset(10, 92), Offset(20, 70), Offset(16, 44),
    ]);
    canvas.drawPath(back, _vGrad(const [Color(0xFF3F5FB0), Color(0xFF7898C2), Color(0xFFB4CCE3)], stops: const [0, 0.55, 1]));
    canvas.drawPath(back, _stroke(line, 1.2));

    // 脖子
    canvas.drawRect(const Rect.fromLTWH(45.5, 49, 9, 14), _fill(const Color(0xFFFBE6DE)));

    // L3 裙 + 胸板 + 围裙
    canvas.drawPath(_poly(const [Offset(30, 62), Offset(70, 62), Offset(82, 100), Offset(18, 100)]), _fill(const Color(0xFF29294B)));
    canvas.drawPath(
        Path()
          ..moveTo(30, 62)
          ..lineTo(70, 62)
          ..lineTo(82, 100),
        _stroke(line, 1.2));
    canvas.drawPath(_poly(const [Offset(42, 62), Offset(58, 62), Offset(60, 78), Offset(40, 78)]), _fill(const Color(0xFFF8F5F8)));
    final apron = Path()
      ..moveTo(34, 76)
      ..quadraticBezierTo(50, 73.6, 66, 76)
      ..lineTo(72, 100)
      ..lineTo(28, 100)
      ..close();
    canvas.drawPath(apron, _fill(const Color(0xFFFBFAFC)));
    canvas.drawPath(
        Path()
          ..moveTo(28, 100)
          ..lineTo(34, 76)
          ..quadraticBezierTo(50, 73.6, 66, 76)
          ..lineTo(72, 100),
        _stroke(const Color(0xFFA9B4D6), 0.9));

    // L4 领口荷叶 + 领结
    for (final x in [41.0, 47.0, 53.0, 59.0]) {
      canvas.drawCircle(Offset(x, 62.4), 3, _fill(const Color(0xFFF8F5F8)));
      canvas.drawCircle(Offset(x, 62.4), 3, _stroke(const Color(0xFFA9B4D6), 0.7));
    }
    final bow = Path()
      ..moveTo(50, 66)
      ..lineTo(42, 61)
      ..quadraticBezierTo(40.5, 66, 42, 72)
      ..close()
      ..moveTo(50, 66)
      ..lineTo(58, 61)
      ..quadraticBezierTo(59.5, 66, 58, 72)
      ..close();
    canvas.drawPath(bow, _fill(const Color(0xFF29294B)));
    canvas.drawCircle(const Offset(50, 66), 2.2, _fill(const Color(0xFF3B3F7A)));
    canvas.drawCircle(const Offset(50, 66), 1.2, _fill(const Color(0xFF6FB2F0)));

    // L5 脸
    _face(canvas);

    // L6 鲸鳍耳
    void fin() {
      final p = _poly(const [Offset(33, 30), Offset(16, 38), Offset(22, 39), Offset(22, 42), Offset(28, 47), Offset(34, 40)]);
      canvas.drawPath(p, _fill(const Color(0xFF2A3166)));
      canvas.drawPath(p, _stroke(line, 1.1));
      for (final x in [24.0, 27.4, 30.8]) {
        canvas.drawCircle(Offset(x, 43.6 + (x - 24) * 0.3), 1.7, _fill(const Color(0xFFFFFFFF)));
      }
    }

    fin();
    _mirror(canvas, fin);

    // L7 刘海 + 呆毛
    final bangs = Path()
      ..moveTo(34, 29)
      ..cubicTo(34, 12, 66, 12, 66, 29)
      ..lineTo(63, 36.5)
      ..quadraticBezierTo(60, 31.4, 57, 33.2)
      ..quadraticBezierTo(54, 31.4, 50, 37.2)
      ..quadraticBezierTo(46, 31.4, 43, 33.2)
      ..quadraticBezierTo(40, 31.4, 37, 36.5)
      ..close();
    canvas.drawPath(bangs, _fill(const Color(0xFF3F5FB0)));
    canvas.drawPath(bangs, _stroke(line, 1.1));
    _rotate(canvas, const Offset(52, 14), sway * 0.14, () {
      final ah = Path()
        ..moveTo(52, 14)
        ..cubicTo(52.5, 8, 55, 2.5, 59, 3.2)
        ..cubicTo(62.5, 4, 60, 8.4, 55, 7.2);
      canvas.drawPath(ah, _stroke(const Color(0xFF2E4A9E), 1.6));
    });

    // L8 女仆头饰
    for (var i = 0; i < 7; i++) {
      final u = i / 6;
      final o = Offset(33 + u * 34, 22.6 - math.sin(u * math.pi) * 6.4);
      canvas.drawCircle(o, 2.6, _fill(const Color(0xFFFFFFFF)));
      canvas.drawCircle(o, 2.6, _stroke(const Color(0xFFA9B4D6), 0.7));
    }
    final hd = Path()
      ..moveTo(31, 20)
      ..quadraticBezierTo(50, 4, 69, 20)
      ..quadraticBezierTo(60, 13.4, 50, 13.2)
      ..quadraticBezierTo(40, 13.4, 31, 20)
      ..close();
    canvas.drawPath(hd, _fill(const Color(0xFFFFFFFF)));
    canvas.drawPath(hd, _stroke(const Color(0xFFA9B4D6), 0.9));
    canvas.drawPath(
        Path()
          ..moveTo(35, 19.2)
          ..quadraticBezierTo(50, 9.6, 65, 19.2)
          ..quadraticBezierTo(50, 12.6, 35, 19.2),
        _fill(const Color(0xFFDCE3F2)));
    // 右侧蓝蝴蝶结
    final bbow = Path()
      ..moveTo(68, 24)
      ..lineTo(72.5, 20.5)
      ..quadraticBezierTo(74, 24, 72.5, 27.5)
      ..close()
      ..moveTo(68, 24)
      ..lineTo(63.5, 20.5)
      ..quadraticBezierTo(62, 24, 63.5, 27.5)
      ..close();
    canvas.drawPath(bbow, _fill(const Color(0xFF5FA8F0)));
    canvas.drawCircle(const Offset(68, 24), 1.3, _fill(const Color(0xFFFFFFFF)));

    // L9 眼
    _eye(canvas, const Offset(43.5, 40),
        rx: 4.2, ry: 4.9,
        top: const Color(0xFFCFE9FB), bottom: const Color(0xFF3F8DE0),
        ring: const Color(0xFF2A62B8), pupil: const Color(0xFF1E4FA8),
        lash: const Color(0xFF1C2C5E), closed: blink);
    _eye(canvas, const Offset(56.5, 40),
        rx: 4.2, ry: 4.9,
        top: const Color(0xFFCFE9FB), bottom: const Color(0xFF3F8DE0),
        ring: const Color(0xFF2A62B8), pupil: const Color(0xFF1E4FA8),
        lash: const Color(0xFF1C2C5E), closed: blink);

    // L10 眉 / 鼻 / 嘴 / 腮红
    canvas.drawPath(
        Path()
          ..moveTo(39.8, 33.4)
          ..quadraticBezierTo(43.5, 31.8, 47.2, 33.2),
        _stroke(const Color(0xFF33549E), 1.0));
    canvas.drawPath(
        Path()
          ..moveTo(52.8, 33.2)
          ..quadraticBezierTo(56.5, 31.8, 60.2, 33.4),
        _stroke(const Color(0xFF33549E), 1.0));
    canvas.drawCircle(const Offset(50, 45), 0.6, _fill(const Color(0xFFE0A79A)));
    _openSmile(canvas);
    _blush(canvas);

    // L11 围裙上的鲸徽
    _whaleMark(canvas, const Offset(50, 88.5), 5.2, const Color(0xFF2E3A78));

    // L12 高光
    canvas.drawPath(
        Path()
          ..moveTo(33, 20.4)
          ..quadraticBezierTo(50, 16.6, 67, 20.4)
          ..quadraticBezierTo(50, 19.2, 33, 20.4),
        _fill(const Color(0x52FFFFFF)));
    for (final x0 in [22.0, 78.0]) {
      canvas.drawPath(
          Path()
            ..moveTo(x0 + (x0 < 50 ? -2 : 2), 34)
            ..quadraticBezierTo(x0 + (x0 < 50 ? -5 : 5), 48, x0 + (x0 < 50 ? -2 : 2), 60),
          _stroke(const Color(0x38FFFFFF), 1.6));
    }
  }

  /// 鲸鱼剪影（身体 + 尾鳍 + 眼 + 水柱）。
  static void _whaleMark(Canvas c, Offset o, double r, Color color) {
    final body = Path()
      ..moveTo(o.dx - r, o.dy)
      ..cubicTo(o.dx - r, o.dy - r * 0.9, o.dx + r * 0.5, o.dy - r * 0.9, o.dx + r * 0.55, o.dy - r * 0.1)
      ..lineTo(o.dx + r * 1.0, o.dy - r * 0.7)
      ..quadraticBezierTo(o.dx + r * 0.95, o.dy - r * 0.05, o.dx + r * 0.8, o.dy)
      ..quadraticBezierTo(o.dx + r * 0.95, o.dy + r * 0.05, o.dx + r * 1.0, o.dy + r * 0.7)
      ..lineTo(o.dx + r * 0.55, o.dy + r * 0.1)
      ..cubicTo(o.dx + r * 0.5, o.dy + r * 0.9, o.dx - r, o.dy + r * 0.9, o.dx - r, o.dy)
      ..close();
    c.drawPath(body, _fill(color));
    c.drawCircle(Offset(o.dx - r * 0.62, o.dy - r * 0.22), r * 0.11, _fill(const Color(0xFFFFFFFF)));
    // 水柱
    final sp = Path()
      ..moveTo(o.dx - r * 0.45, o.dy - r * 0.8)
      ..quadraticBezierTo(o.dx - r * 0.7, o.dy - r * 1.3, o.dx - r * 0.95, o.dy - r * 1.25)
      ..moveTo(o.dx - r * 0.45, o.dy - r * 0.8)
      ..quadraticBezierTo(o.dx - r * 0.4, o.dy - r * 1.45, o.dx - r * 0.1, o.dy - r * 1.55);
    c.drawPath(sp, _stroke(color, r * 0.16));
  }

  // ─────────────────────── ZCode · 黑猫狐狸娘（黑狐娘） ───────────────────────

  void _catfox(Canvas canvas) {
    final t = this.t;
    final sway = math.sin(t * _tau);
    final blink = _blink(t);
    final twitch = _twitch(t, 0.52, 0.10);
    const line = Color(0xFF000000);
    const hairDark = Color(0xFF0E0E14);
    const hairLite = Color(0xFF23232E);
    const fur = Color(0xFF14131A);
    const white = Color(0xFFF4F2F6);
    const skin = Color(0xFFFCF0EC);
    const silver = Color(0xFFC9CED6);

    // L1 狐尾（右后）
    _rotate(canvas, const Offset(72, 84), sway * 0.12, () {
      final tail = Path()
        ..moveTo(70, 78)
        ..quadraticBezierTo(78, 62, 92, 50)
        ..quadraticBezierTo(100, 55, 99, 66)
        ..quadraticBezierTo(96, 84, 84, 96)
        ..quadraticBezierTo(78, 96, 72, 92)
        ..close();
      canvas.drawPath(tail, _fill(fur));
      canvas.save();
      canvas.clipPath(tail);
      canvas.drawCircle(const Offset(95.5, 57), 8.5, _fill(white));
      canvas.restore();
      // 外缘锯齿毛簇
      for (var i = 0; i < 7; i++) {
        final u = i / 6;
        canvas.drawCircle(Offset(98.2 - u * 11.5, 63 + u * 31), 1.5, _fill(fur));
      }
      canvas.drawPath(tail, _stroke(line, 1.1));
    });

    // L2 后发（黑色长直发）
    final back = Path()
      ..moveTo(28, 20)
      ..cubicTo(30, 8, 70, 8, 72, 20)
      ..lineTo(78, 60)
      ..quadraticBezierTo(79, 82, 74, 96)
      ..lineTo(26, 96)
      ..quadraticBezierTo(21, 82, 22, 60)
      ..close();
    canvas.drawPath(back, _vGrad(const [hairDark, hairLite]));
    canvas.save();
    canvas.clipPath(back);
    // 右后两缕蓝色内层发
    canvas.drawPath(
        Path()
          ..moveTo(70, 30)
          ..quadraticBezierTo(77, 55, 72.5, 93),
        _stroke(const Color(0xFF2F5BD8), 1.5));
    canvas.drawPath(
        Path()
          ..moveTo(74.5, 30)
          ..quadraticBezierTo(81, 55, 77.5, 91),
        _stroke(const Color(0xFF2F5BD8), 1.0));
    canvas.restore();
    canvas.drawPath(back, _stroke(line, 1.1));

    // L3 狐耳（横向张开的阔耳）
    void ear() {
      _rotate(canvas, const Offset(30, 22), -twitch * 0.12, () {
        final outer = Path()
          ..moveTo(27, 24)
          ..quadraticBezierTo(26, 12, 21, 2)
          ..quadraticBezierTo(34, 8, 44, 15)
          ..quadraticBezierTo(36, 18.5, 27, 24)
          ..close();
        canvas.drawPath(outer, _fill(fur));
        final inner = Path()
          ..moveTo(28, 21.4)
          ..quadraticBezierTo(27.6, 13, 23.6, 5.4)
          ..quadraticBezierTo(33, 10, 40.4, 15.2)
          ..quadraticBezierTo(34, 18, 28, 21.4)
          ..close();
        canvas.drawPath(inner, _fill(white));
        for (final x in [27.2, 31.0, 35.0]) {
          canvas.drawArc(Rect.fromCenter(center: Offset(x, 20.2), width: 4.4, height: 3), math.pi * 1.08, math.pi * 0.84, false, _stroke(white, 0.9));
        }
        canvas.drawPath(outer, _stroke(line, 1.1));
      });
    }

    ear();
    _mirror(canvas, ear);

    // 脖子 + L4 衬衫 / 黑色前裙片 / 黑缎带 + Z 徽
    canvas.drawRect(const Rect.fromLTWH(46, 49, 8, 13), _fill(skin));
    final shirt = _poly(const [Offset(32, 60), Offset(68, 60), Offset(72, 100), Offset(28, 100)]);
    canvas.drawPath(shirt, _fill(const Color(0xFFFBFAFD)));
    canvas.drawPath(
        Path()
          ..moveTo(28, 100)
          ..lineTo(32, 60)
          ..lineTo(68, 60)
          ..lineTo(72, 100),
        _stroke(const Color(0xFF8A94AD), 1.0));
    final panel = Path()
      ..moveTo(36, 74)
      ..lineTo(64, 74)
      ..lineTo(69, 100)
      ..lineTo(31, 100)
      ..close();
    canvas.drawPath(panel, _fill(fur));
    const cross = [Offset(44, 82), Offset(56, 82), Offset(50, 91), Offset(39, 94), Offset(61, 94)];
    for (final p in cross) {
      canvas.drawPath(
          Path()
            ..moveTo(p.dx - 1.5, p.dy)
            ..lineTo(p.dx + 1.5, p.dy)
            ..moveTo(p.dx, p.dy - 1.5)
            ..lineTo(p.dx, p.dy + 1.5),
          _stroke(white, 0.8));
    }
    final ribbon = Path()
      ..moveTo(50, 58.5)
      ..lineTo(42.6, 54.6)
      ..quadraticBezierTo(40.8, 58.5, 42.6, 62.4)
      ..close()
      ..moveTo(50, 58.5)
      ..lineTo(57.4, 54.6)
      ..quadraticBezierTo(59.2, 58.5, 57.4, 62.4)
      ..close();
    canvas.drawPath(ribbon, _fill(const Color(0xFF131219)));
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: const Offset(50, 58.5), width: 5, height: 5), const Radius.circular(1.1)),
        _fill(silver));
    _zGlyph(canvas, const Offset(50, 58.5), 3.2, const Color(0xFF131219));

    // L5 脸
    _face(canvas, skin: skin, line: const Color(0xFFC98F86));

    // L6 刘海（中分）+ 鬓发
    final bangs = Path()
      ..moveTo(35.5, 37)
      ..cubicTo(33, 18, 44, 10.5, 50, 12.5)
      ..cubicTo(56, 10.5, 67, 18, 64.5, 37)
      ..lineTo(62, 30.5)
      ..quadraticBezierTo(58.5, 26, 55, 27.6)
      ..quadraticBezierTo(52.5, 26.6, 50, 32.4)
      ..quadraticBezierTo(47.5, 26.6, 45, 27.6)
      ..quadraticBezierTo(41.5, 26, 38, 30.5)
      ..close();
    canvas.drawPath(bangs, _fill(hairDark));
    canvas.drawPath(bangs, _stroke(line, 1.1));
    void lock() {
      final l = Path()
        ..moveTo(35, 29)
        ..quadraticBezierTo(31.2, 42, 34.2, 56)
        ..quadraticBezierTo(37.4, 48, 37.8, 35)
        ..close();
      canvas.drawPath(l, _fill(hairDark));
      canvas.drawPath(l, _stroke(line, 1.0));
    }

    lock();
    _mirror(canvas, lock);

    // L7 眼罩推到额头 + 白荷叶 + 闭眼绣 + Z 徽 + 铃铛
    for (var i = 0; i < 8; i++) {
      final x = 36.6 + i * 3.83;
      canvas.drawCircle(Offset(x, 18.2), 1.25, _fill(white));
      canvas.drawCircle(Offset(x, 25.6), 1.25, _fill(white));
    }
    canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(35, 17.6, 30, 8.6), const Radius.circular(3)), _fill(fur));
    for (final cx in [42.6, 52.4]) {
      canvas.drawArc(Rect.fromCenter(center: Offset(cx, 22), width: 5, height: 2.6), 0, math.pi, false, _stroke(const Color(0xFF9C9AAE), 0.8));
    }
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: const Offset(61.4, 21.9), width: 5.4, height: 5.4), const Radius.circular(1.1)),
        _fill(silver));
    _zGlyph(canvas, const Offset(61.4, 21.9), 3.4, fur);
    void bell() {
      canvas.drawLine(const Offset(35.6, 23), const Offset(33.4, 28.6), _stroke(const Color(0xFF7FA8EE), 0.9));
      canvas.drawCircle(const Offset(33.2, 30.4), 2.0, _fill(silver));
      canvas.drawCircle(const Offset(33.2, 30.4), 2.0, _stroke(const Color(0xFF4A4E58), 0.5));
      canvas.drawLine(const Offset(32.4, 31.6), const Offset(34.0, 31.6), _stroke(const Color(0xFF4A4E58), 0.5));
    }

    bell();
    _mirror(canvas, bell);

    // 眼（灰蓝，温柔）
    _eye(canvas, const Offset(43.5, 39.5),
        rx: 3.8, ry: 4.7,
        top: const Color(0xFF8C9ABF), bottom: const Color(0xFF516081),
        ring: const Color(0xFF3A4560), pupil: const Color(0xFF1F2740),
        lash: const Color(0xFF0B0B10), closed: blink);
    _eye(canvas, const Offset(56.5, 39.5),
        rx: 3.8, ry: 4.7,
        top: const Color(0xFF8C9ABF), bottom: const Color(0xFF516081),
        ring: const Color(0xFF3A4560), pupil: const Color(0xFF1F2740),
        lash: const Color(0xFF0B0B10), closed: blink);

    // L8 嘴 / 腮红
    canvas.drawPath(
        Path()
          ..moveTo(47, 47.2)
          ..quadraticBezierTo(50, 49, 53, 47.2),
        _stroke(const Color(0xFFC9807A), 1.0));
    _blush(canvas, color: const Color(0xFFF9C9C9), alpha: 0.45);

    // L9 黑书册（最前层，左侧）
    final book = RRect.fromRectAndRadius(const Rect.fromLTWH(16, 30, 18, 32), const Radius.circular(1.6));
    canvas.drawRRect(book, _fill(const Color(0xFF131219)));
    canvas.drawRRect(book, _stroke(const Color(0x66FFFFFF), 0.7));
    canvas.drawLine(const Offset(18.2, 32.5), const Offset(18.2, 59.5), _stroke(const Color(0x80FFFFFF), 0.6));
    _zGlyph(canvas, const Offset(25.6, 44.5), 8, white, w: 1.6);

    // L10 高光：发顶天使环 + 右缘轮廓光
    canvas.drawPath(
        Path()
          ..moveTo(36, 16.4)
          ..quadraticBezierTo(50, 11.6, 64, 16.4)
          ..quadraticBezierTo(50, 13.6, 36, 16.4),
        _fill(const Color(0x2EFFFFFF)));
    canvas.drawPath(
        Path()
          ..moveTo(72.4, 22)
          ..quadraticBezierTo(78.4, 52, 74.4, 94),
        _stroke(const Color(0x66FFFFFF), 1.2));
  }

  // ─────────────────────── Antigravity · 哈基米（Gemini 娘） ───────────────────────

  void _hachimi(Canvas canvas) {
    final t = this.t;
    final sway = math.sin(t * _tau);
    final blink = _blink(t);
    final twitch = _twitch(t, 0.36, 0.10);
    const line = Color(0xFF2A1F4A);
    const hairTop = Color(0xFF6C6BB6);
    const hairMid = Color(0xFF9671CE);
    const hairTip = Color(0xFFD59BE8);
    final irid = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF8FD3F5), Color(0xFFC9A0F5), Color(0xFFF5A0C8)],
      ).createShader(_unit);
    irid.isAntiAlias = true;

    // L1 猫尾（左后）
    _rotate(canvas, const Offset(36, 86), sway * 0.14, () {
      final tail = Path()
        ..moveTo(37, 88)
        ..quadraticBezierTo(24, 97, 14, 94.5)
        ..quadraticBezierTo(4, 92, 6, 78)
        ..quadraticBezierTo(8, 86.5, 16, 87.5)
        ..quadraticBezierTo(26, 88.5, 34, 82.5)
        ..close();
      canvas.drawPath(tail, _vGrad(const [hairTop, hairMid], begin: Alignment.bottomRight, end: Alignment.topLeft));
      canvas.drawPath(tail, _stroke(line, 1.1));
    });

    // L2 后发（大波浪）
    final back = Path()
      ..moveTo(50, 11)
      ..cubicTo(28, 11, 16, 26, 14, 44)
      ..cubicTo(10, 58, 5, 74, 9, 93)
      ..quadraticBezierTo(26, 97, 50, 94)
      ..quadraticBezierTo(74, 97, 91, 93)
      ..cubicTo(95, 74, 90, 58, 86, 44)
      ..cubicTo(84, 26, 72, 11, 50, 11)
      ..close();
    canvas.drawPath(back, _vGrad(const [hairTop, hairMid, hairTip], stops: const [0, 0.5, 1]));
    canvas.save();
    canvas.clipPath(back);
    // 左偏蓝 / 右偏紫
    canvas.drawRect(
        const Rect.fromLTWH(0, 0, 50, 100),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0x3D8FD3F5), Color(0x008FD3F5)],
          ).createShader(_unit));
    canvas.drawRect(
        const Rect.fromLTWH(50, 0, 50, 100),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.centerRight,
            end: Alignment.centerLeft,
            colors: [Color(0x40F5A0C8), Color(0x00F5A0C8)],
          ).createShader(_unit));
    // 两侧各 3 个外卷螺旋
    for (var i = 0; i < 3; i++) {
      final y = 40.0 + i * 19;
      final cl = Offset(13 + i * 1.5, y);
      final cr = Offset(87 - i * 1.5, y);
      for (final c in [cl, cr]) {
        canvas.drawArc(Rect.fromCircle(center: c, radius: 4.2), 0, math.pi * 1.6, false, _stroke(hairTop, 1.0));
        canvas.drawArc(Rect.fromCircle(center: c, radius: 2.0), 0.4, math.pi * 1.4, false, _stroke(hairTop, 0.9));
      }
    }
    canvas.restore();
    canvas.drawPath(back, _stroke(line, 1.1));

    // L3 猫耳（外毛紫蓝、内耳粉、耳根白毛簇）
    void ear() {
      _rotate(canvas, const Offset(32, 22), -twitch * 0.10, () {
        final outer = Path()
          ..moveTo(24, 23)
          ..quadraticBezierTo(23, 11, 26, 2)
          ..quadraticBezierTo(35, 8, 42, 14)
          ..quadraticBezierTo(33, 17.5, 24, 23)
          ..close();
        canvas.drawPath(outer, _vGrad(const [hairTop, hairMid]));
        final inner = Path()
          ..moveTo(26, 19.6)
          ..quadraticBezierTo(25.8, 11.6, 27, 5.4)
          ..quadraticBezierTo(33.2, 10, 38, 13.8)
          ..quadraticBezierTo(32, 16.4, 26, 19.6)
          ..close();
        canvas.drawPath(inner, _fill(const Color(0xFFE9A0B8)));
        canvas.drawArc(Rect.fromCenter(center: const Offset(31.5, 11.2), width: 7, height: 5), math.pi * 1.15, math.pi * 0.7, false, _stroke(const Color(0xFFF9B9CE), 1.2));
        // 耳根白毛簇
        for (final x in [27.5, 30.5, 33.5]) {
          canvas.drawCircle(Offset(x, 20.2), 1.5, _fill(const Color(0xFFFFFFFF)));
        }
        canvas.drawPath(outer, _stroke(line, 1.1));
      });
    }

    ear();
    _mirror(canvas, ear);

    // L4 呆毛
    canvas.drawPath(
        Path()
          ..moveTo(50, 12)
          ..cubicTo(51.5, 7, 56.5, 3, 57.6, 4.6)
          ..cubicTo(58.4, 6.2, 56, 9.4, 54, 10.4),
        _stroke(hairTop, 1.4));

    // L5 上衣 / 袖 / 腰链
    canvas.drawRect(const Rect.fromLTWH(45.5, 48, 9, 15), _fill(const Color(0xFFFCDFD6)));
    // 露肩
    canvas.drawPath(
        Path()
          ..moveTo(34, 62)
          ..quadraticBezierTo(26, 64, 24, 74)
          ..lineTo(76, 74)
          ..quadraticBezierTo(74, 64, 66, 62)
          ..close(),
        _fill(const Color(0xFFFCDFD6)));
    // 短裙
    canvas.drawPath(_poly(const [Offset(33, 82), Offset(67, 82), Offset(71, 100), Offset(29, 100)]), _fill(const Color(0xFF1A1638)));
    // 上衣
    final top = _poly(const [Offset(34, 60), Offset(66, 60), Offset(64, 84), Offset(36, 84)]);
    canvas.drawPath(top, _fill(const Color(0xFF251E47)));
    canvas.drawPath(
        Path()
          ..moveTo(36, 84)
          ..lineTo(34, 60)
          ..lineTo(66, 60)
          ..lineTo(64, 84),
        _stroke(line, 1.1));
    // 胸前四角星晶体
    canvas.drawPath(_star4(const Offset(50, 68), 4.2), irid);
    canvas.drawPath(_star4(const Offset(50, 68), 4.2), _stroke(const Color(0xCCFFFFFF), 0.5));
    // 观察者左：白色分离袖（两层荷叶边）
    final sleeveL = Path()
      ..moveTo(24, 70)
      ..lineTo(33, 70)
      ..lineTo(33, 100)
      ..lineTo(24, 100)
      ..close();
    canvas.drawPath(sleeveL, _fill(const Color(0xFFF8F6FB)));
    for (final y in [80.0, 90.0]) {
      for (var i = 0; i < 4; i++) {
        canvas.drawCircle(Offset(24.8 + i * 2.4, y), 1.6, _fill(const Color(0xFFF8F6FB)));
        canvas.drawCircle(Offset(24.8 + i * 2.4, y), 1.6, _stroke(const Color(0xFFC9BEDF), 0.5));
      }
    }
    // 观察者右：靛蓝宽袖 + 白领衬 + 金边
    final sleeveR = Path()
      ..moveTo(67, 70)
      ..lineTo(78, 70)
      ..lineTo(80, 100)
      ..lineTo(67, 100)
      ..close();
    canvas.drawPath(sleeveR, _fill(const Color(0xFF2D2658)));
    canvas.drawPath(sleeveR, _stroke(line, 1.1));
    canvas.drawPath(
        Path()
          ..moveTo(67.6, 72)
          ..lineTo(77.4, 72),
        _stroke(const Color(0xFFF8F6FB), 1.6));
    canvas.drawPath(
        Path()
          ..moveTo(67.6, 74)
          ..lineTo(77.8, 74),
        _stroke(const Color(0xFFE5B85C), 1.0));
    // 腰链挂 3 颗小星
    canvas.drawPath(
        Path()
          ..moveTo(36, 88)
          ..quadraticBezierTo(50, 92.4, 64, 88),
        _stroke(const Color(0xFFE5B85C), 0.9));
    for (final x in [42.0, 50.0, 58.0]) {
      canvas.drawPath(_star4(Offset(x, x == 50 ? 93.2 : 91.4), 1.7), _fill(const Color(0xFFE5B85C)));
    }

    // L6 脸
    _face(canvas, skin: const Color(0xFFFCDFD6));

    // L7 刘海（中分，下缘 5 尖）
    final bangs = Path()
      ..moveTo(35.5, 37)
      ..cubicTo(33, 18, 44, 10.5, 50, 12.5)
      ..cubicTo(56, 10.5, 67, 18, 64.5, 37)
      ..lineTo(64, 31.5)
      ..quadraticBezierTo(61, 26.4, 58, 27.4)
      ..quadraticBezierTo(54, 26.2, 50, 32.4)
      ..quadraticBezierTo(46, 26.2, 42, 27.4)
      ..quadraticBezierTo(39, 26.4, 36, 31.5)
      ..close();
    canvas.drawPath(bangs, _vGrad(const [hairTop, Color(0xFF8B84CC)]));
    canvas.drawPath(bangs, _stroke(line, 1.1));

    // L8 四角星发饰 + 漂浮星
    final tw = math.sin(t * _tau * 2);
    canvas.drawPath(_star4(const Offset(67, 15), 9.5 * (1 + tw * 0.04)), irid);
    canvas.drawPath(_star4(const Offset(67, 15), 9.5), _stroke(const Color(0x80FFFFFF), 0.6));
    canvas.drawPath(_star4(const Offset(67, 15), 5.2), _fill(const Color(0x99FFFFFF)));
    canvas.drawCircle(const Offset(67, 15), 1.1, _fill(const Color(0xFFFFFFFF)));
    const floating = [(Offset(19, 20), 4.0), (Offset(86, 12), 5.0), (Offset(82, 44), 3.0)];
    for (var i = 0; i < floating.length; i++) {
      final (o, r) = floating[i];
      final a = 0.75 * (0.65 + 0.35 * math.sin(t * _tau * 2 + i * 2.1));
      final bob = Offset(0, math.sin(t * _tau + i * 1.7) * 1.2);
      canvas.saveLayer(Rect.fromCircle(center: o + bob, radius: r + 2), _fill(Colors.white.withValues(alpha: a)));
      canvas.drawPath(_star4(o + bob, r), irid);
      canvas.restore();
    }

    // L9 异色瞳：观察者左红、右金
    _eye(canvas, const Offset(43.5, 39),
        rx: 3.8, ry: 4.8,
        top: const Color(0xFFE23B57), bottom: const Color(0xFFB01F3A),
        ring: const Color(0xFF8E1830), pupil: const Color(0xFF3A2438),
        lash: line, closed: blink);
    _eye(canvas, const Offset(56.5, 39),
        rx: 3.8, ry: 4.8,
        top: const Color(0xFFF7CF82), bottom: const Color(0xFFE6AB54),
        ring: const Color(0xFFC98A32), pupil: const Color(0xFF3A2438),
        lash: line, closed: blink);

    // L10 眉 / 嘴 / 腮红
    for (final x0 in [39.8, 52.8]) {
      canvas.drawPath(
          Path()
            ..moveTo(x0, 32.4)
            ..quadraticBezierTo(x0 + 3.7, 30.8, x0 + 7.4, 32.2),
          _stroke(const Color(0xFF5B4A9A), 1.0));
    }
    _softSmile(canvas, const Color(0xFFB5606A));
    _blush(canvas, color: const Color(0xFFF7B4B4), alpha: 0.5);

    // L11 星芒粒子
    const sparks = [
      (Offset(10, 34), 2.6), (Offset(90, 30), 3.2), (Offset(24, 8), 3.4),
      (Offset(78, 60), 2.4), (Offset(12, 64), 2.2), (Offset(92, 78), 2.8),
    ];
    for (var i = 0; i < sparks.length; i++) {
      final (o, r) = sparks[i];
      final a = 0.6 * (0.5 + 0.5 * math.sin(t * _tau * 2.4 + i * 1.3));
      canvas.saveLayer(Rect.fromCircle(center: o, radius: r + 2), _fill(Colors.white.withValues(alpha: a)));
      canvas.drawPath(_star4(o, r), i.isEven ? _fill(const Color(0xFFFFFFFF)) : irid);
      canvas.restore();
    }

    // L12 高光
    canvas.drawPath(
        Path()
          ..moveTo(36, 14.6)
          ..quadraticBezierTo(50, 9.8, 64, 14.6)
          ..quadraticBezierTo(50, 11.8, 36, 14.6),
        _fill(const Color(0x59FFFFFF)));
    canvas.drawPath(
        Path()
          ..moveTo(8, 36)
          ..quadraticBezierTo(50, 32, 92, 36)
          ..quadraticBezierTo(50, 35.2, 8, 36),
        _fill(const Color(0x4DC9A0F5)));
  }
}
