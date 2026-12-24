import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart' show PointerDeviceKind, VelocityTracker;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'tech_theme.dart';

// ═══════════════════════════════════════════════════════════════════════════
// 点击特效：触点小范围画面扭曲（快照透镜）+ 波纹样扩散环（根作用域一次包裹）。
//
// 复测修正（真机反馈）：旧实现的「6 火花」在视觉上呈齿轮形态；且 ticker 重启后
// 帧时钟归零、涟漪出生时间戳仍是旧值 → 年龄被 clamp 成 0 → 特效先「卡住」再动。
// 现改为每颗涟漪自带 Stopwatch 计龄（与时钟无关，绝不冻结），形态只有
// 「透镜扭曲 + 正弦扰动的水波环」，无火花无齿轮无延迟。
// ═══════════════════════════════════════════════════════════════════════════

class TapRippleScope extends StatefulWidget {
  const TapRippleScope({super.key, required this.child, this.color});

  final Widget child;

  /// 涟漪主色；null 时跟随当前主题主色。
  final Color? color;

  @override
  State<TapRippleScope> createState() => _TapRippleScopeState();
}

class _Ripple {
  _Ripple(this.center) : _sw = Stopwatch()..start();
  final Offset center;
  final Stopwatch _sw;

  /// 触点处画面快照（扭曲透镜采样用）；捕捉异步完成前为 null（只画水波环）。
  ui.Image? snapshot;

  double get age => _sw.elapsedMicroseconds / 1e6;
}

/// 帧时钟（notifyListeners 受保护 → 包一层公开口）。
class _FrameClock extends ChangeNotifier {
  void tick() => notifyListeners();
}

class _TapRippleScopeState extends State<TapRippleScope>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final List<_Ripple> _ripples = [];
  final _boundaryKey = GlobalKey();

  /// 帧时钟（Ticker 不是 Listenable，包一层给 painter 当 repaint 信号）。
  final _FrameClock _frame = _FrameClock();

  void _onPointerDown(PointerDownEvent e) {
    // 同屏最多保留两颗涟漪（快速连点丢最老的并回收快照，成本有界）
    while (_ripples.length >= 2) {
      final old = _ripples.removeAt(0);
      old.snapshot?.dispose();
      old.snapshot = null;
    }
    final r = _Ripple(e.localPosition);
    _ripples.add(r);
    _captureSnapshot(r);
    if (!_ticker.isActive) _ticker.start();
  }

  /// 抓触点画面（低倍率一次抓帧，扭曲透镜采样）；失败/测试环境静默跳过。
  Future<void> _captureSnapshot(_Ripple r) async {
    if (_ripples.any((x) => x.snapshot != null)) return;
    final renderObj = _boundaryKey.currentContext?.findRenderObject();
    if (renderObj is! RenderRepaintBoundary || !renderObj.attached) return;
    try {
      final size = renderObj.size;
      if (size.isEmpty) return;
      // 低倍率（0.75x）抓帧：透镜采样够用且内存减半
      final image = await renderObj.toImage(pixelRatio: 0.75);
      if (!mounted || r.age > 0.5) {
        image.dispose();
        return;
      }
      setState(() => r.snapshot = image);
    } catch (_) {
      // 测试/host 环境 toImage 不可用：无快照只画水波环
    }
  }

  void _tick(Duration elapsed) {
    _disposeDeadRipples();
    if (_ripples.isEmpty) {
      _ticker.stop();
    }
    setState(() {});
    _frame.tick();
  }

  void _disposeDeadRipples() {
    for (var i = _ripples.length - 1; i >= 0; i--) {
      final r = _ripples[i];
      if (r.age > _RipplePainter.duration) {
        r.snapshot?.dispose();
        r.snapshot = null;
        _ripples.removeAt(i);
      }
    }
  }

  @override
  void dispose() {
    for (final r in _ripples) {
      r.snapshot?.dispose();
      r.snapshot = null;
    }
    _ripples.clear();
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(key: _boundaryKey, child: widget.child),
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _RipplePainter(_ripples, color,
                      repaint: _ripples.isNotEmpty ? _frame : null),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RipplePainter extends CustomPainter {
  _RipplePainter(this.ripples, this.color, {Listenable? repaint})
      : super(repaint: repaint);

  static const duration = 0.78; // 总时长
  static const distortSpan = 0.42; // 扭曲透镜活跃期（前段）
  static const lensRadius = 44.0; // 透镜半径

  final List<_Ripple> ripples;
  final Color color;

  /// 波纹环：r(θ) = 基线 + 两列行波叠加 → 边缘随角相位起伏的「水波」而非正圆。
  static Path _waveRing(Offset c, double baseR, double amp, double t,
      {int k1 = 7, int k2 = 11, double segments = 56}) {
    final path = Path();
    for (var i = 0; i <= segments; i++) {
      final th = i / segments * math.pi * 2;
      final r = baseR +
          amp * math.sin(k1 * th - t * 5.2) +
          amp * 0.45 * math.sin(k2 * th + t * 3.1);
      final p = Offset(c.dx + math.cos(th) * r, c.dy + math.sin(th) * r);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final r in ripples) {
      final age = r.age;
      final raw = (age / duration).clamp(0.0, 1.0);
      final fade = 1 - raw;

      // ── 1. 触点小范围画面扭曲（快照透镜：放大 + 折射光环）──
      final dp = (age / distortSpan).clamp(0.0, 1.0);
      final snap = r.snapshot;
      if (snap != null && dp < 1) {
        final bulge = 1 + 0.11 * math.sin(dp * math.pi); // 中段放大最强
        final lensR = lensRadius * (0.55 + 0.45 * Curves.easeOutQuad.transform(dp));
        final waveEdge = 3.2 * (1 - dp);
        final clip = _waveRing(r.center, lensR, waveEdge, age);
        canvas.save();
        canvas.clipPath(clip);
        // 采样区（源）与落区（目标）：目标比源大 → 局部放大扭曲
        final scale = snap.width / size.width; // 快照分辨率 → 逻辑像素
        final srcRect = Rect.fromCircle(center: r.center, radius: lensR);
        final src = Rect.fromLTRB(srcRect.left * scale, srcRect.top * scale,
            srcRect.right * scale, srcRect.bottom * scale);
        final dst =
            Rect.fromCircle(center: r.center, radius: lensR * bulge);
        canvas.drawImageRect(snap, src, dst, Paint());
        // 折射亮环（透镜边缘的水膜高光）
        canvas.drawPath(
            _waveRing(r.center, lensR * 0.92, waveEdge * 0.8, age + 0.4),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = Colors.white.withValues(alpha: 0.35 * (1 - dp)));
        canvas.restore();
      }

      // ── 2. 外圈扩散水波环（两道错拍，边缘行波扰动）──
      final e1 = Curves.easeOutCubic.transform(raw);
      final e2 = Curves.easeOutQuad.transform((age / (duration * 0.8)).clamp(0.0, 1.0));
      canvas.drawPath(
          _waveRing(r.center, 10 + 78 * e1, 4.5 * fade + 1.2, age),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6 * (1 - raw) + 0.5
            ..color = color.withValues(alpha: 0.8 * fade));
      canvas.drawPath(
          _waveRing(r.center, 6 + 52 * e2, 3.2 * fade + 0.8, age + 0.9),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.1
            ..color = Colors.white.withValues(alpha: 0.5 * fade));
      // 柔光填充（随波纹环扩散）
      canvas.drawCircle(
          r.center,
          34 + 30 * e1,
          Paint()
            ..shader = RadialGradient(colors: [
              Colors.white.withValues(alpha: 0.12 * fade),
              color.withValues(alpha: 0),
            ]).createShader(Rect.fromCircle(center: r.center, radius: 70)));
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) => true;
}

// ═══════════════════════════════════════════════════════════════════════════
// 滑动特效：全局滚动物理（惯性回弹）+ 边缘触觉/辉光反馈 + 左缘滑动返回
// ═══════════════════════════════════════════════════════════════════════════

/// 全局滚动行为：iOS 式回弹物理（惯性）覆盖所有平台；overscroll 由
/// [TechScrollFeedback] 提供边缘辉光 + 触觉（不用 Android 默认发光条）。
class TechScrollBehavior extends MaterialScrollBehavior {
  const TechScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(decelerationRate: ScrollDecelerationRate.fast);

  @override
  Widget buildOverscrollIndicator(
          BuildContext context, Widget child, ScrollableDetails details) =>
      child; // 回弹物理自带 overshoot；边缘反馈交给 TechScrollFeedback
}

/// 列表/页面滑动反馈 v2（复测 #4：要「真机可感知」）：
/// ① **滚动彗星**——右缘发光位置指示器，滚动期间恒亮（旧版只在撞边瞬间闪，
///   正常滑动全程无反馈）；停止滚动 600ms 后淡出；
/// ② 边缘辉光 + 触觉——滚到上下边缘继续用力时触发；
/// ③ 惯性回弹物理由全局 [TechScrollBehavior] 提供。
class TechScrollFeedback extends StatefulWidget {
  const TechScrollFeedback({super.key, required this.child, this.color});

  final Widget child;

  /// 辉光色；null 时取主题主色。
  final Color? color;

  @override
  State<TechScrollFeedback> createState() => _TechScrollFeedbackState();
}

class _TechScrollFeedbackState extends State<TechScrollFeedback>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glow =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  Duration _lastHaptic = Duration.zero;
  final Stopwatch _hapticGate = Stopwatch()..start();

  // ── 滚动彗星（右缘位置指示器）──
  late final Ticker _cometTicker = createTicker(_cometTick);
  double _cometAlpha = 0;
  double? _frac; // 滚动进度 0..1

  void _cometTick(Duration elapsed) {
    if (_cometAlpha <= 0) {
      _cometTicker.stop();
      return;
    }
    setState(() => _cometAlpha = (_cometAlpha - 0.06).clamp(0.0, 1.0));
  }

  bool _feedback(ScrollNotification n, bool top) {
    final atEdge = top
        ? (n.metrics.pixels <= n.metrics.minScrollExtent)
        : (n.metrics.pixels >= n.metrics.maxScrollExtent);
    final pushing = top
        ? (n.metrics.pixels < n.metrics.minScrollExtent + 0.5 ||
            (n is OverscrollNotification && n.overscroll < 0))
        : (n.metrics.pixels > n.metrics.maxScrollExtent - 0.5 ||
            (n is OverscrollNotification && n.overscroll > 0));
    if (!atEdge || !pushing) return false;
    final now = _hapticGate.elapsed;
    if (now - _lastHaptic < const Duration(milliseconds: 650)) return false;
    _lastHaptic = now;
    HapticFeedback.selectionClick();
    if (!_glow.isAnimating) _glow.forward(from: 0);
    return true;
  }

  @override
  void dispose() {
    _glow.dispose();
    _cometTicker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.depth != 0 || !n.metrics.hasContentDimensions) return false;
        if (n is ScrollUpdateNotification ||
            n is OverscrollNotification ||
            n is ScrollEndNotification) {
          _feedback(n, true);
          _feedback(n, false);
        }
        // 彗星：滚动期间恒亮（用户在动的每帧都刷新），停止后渐隐
        if (n is ScrollUpdateNotification || n is OverscrollNotification) {
          final max = n.metrics.maxScrollExtent - n.metrics.minScrollExtent;
          if (max > 1) {
            final f = (n.metrics.pixels / max).clamp(0.0, 1.0);
            final show = (n.metrics.pixels > n.metrics.minScrollExtent + 1) &&
                (n.metrics.pixels < n.metrics.maxScrollExtent - 1);
            if ((f != _frac || _cometAlpha < 1) && show) {
              setState(() {
                _frac = f;
                _cometAlpha = 1;
              });
              if (!_cometTicker.isActive) _cometTicker.start();
            }
          }
        }
        return false;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          // 右缘滚动彗星（位置指示 + 发光尾迹）
          if (_frac != null && _cometAlpha > 0)
            Positioned(
              right: 2,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: LayoutBuilder(builder: (context, cons) {
                  final track = cons.maxHeight - 72;
                  final y = 36 + track * _frac!;
                  return Stack(children: [
                    Positioned(
                      top: y - 16,
                      right: 0,
                      child: Container(
                        width: 3,
                        height: 32,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(3),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              color.withValues(alpha: 0),
                              color.withValues(alpha: 0.55 * _cometAlpha),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: y - 5,
                      right: 0,
                      child: Container(
                        width: 4.5,
                        height: 10,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          color: color.withValues(alpha: 0.9 * _cometAlpha),
                          boxShadow: [
                            BoxShadow(
                              color: color.withValues(alpha: 0.6 * _cometAlpha),
                              blurRadius: 7,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ]);
                }),
              ),
            ),
          // 顶/底边缘辉光（overscroll 时闪一下）
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _glow,
                builder: (context, _) {
                  final t = Curves.easeOutCubic.transform(1 - _glow.value);
                  return Container(
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          color.withValues(alpha: 0.28 * t),
                          color.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _glow,
                builder: (context, _) {
                  final t = Curves.easeOutCubic.transform(1 - _glow.value);
                  return Container(
                    height: 36,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          color.withValues(alpha: 0.22 * t),
                          color.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 滑动风纹（复测 #4：首页轮播等横向 Scrollable 的「跟手」视觉反馈）——
/// 拖拽/甩动期间按滚动速度在滚动轴两侧画速度线 + 侧缘辉光，方向与速度
/// 实时跟随手指；停止后 ~0.3s 淡出。挂在 Scrollable 外一层即可，
/// 只响应 depth 0 的滚动通知，不与轮播手势竞争。
class SwipeStreakScope extends StatefulWidget {
  const SwipeStreakScope({
    super.key,
    required this.child,
    this.color,
    this.axis = Axis.horizontal,
  });

  final Widget child;
  final Color? color;
  final Axis axis;

  @override
  State<SwipeStreakScope> createState() => _SwipeStreakScopeState();
}

class _SwipeStreakScopeState extends State<SwipeStreakScope>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _FrameClock _frame = _FrameClock();

  /// 平滑滚动速度（逻辑 px/帧；带符号：+ = 向页序增大方向滚）。
  double _v = 0;
  bool _live = false; // 有滚动活动
  double? _lastPixels;
  double _alpha = 0;

  void _tick(Duration elapsed) {
    // 惯性衰减：无新滚动帧 → 速度与透明度一起回落
    _v *= 0.88;
    if (_alpha > 0) {
      _alpha = _live ? 1 : (_alpha - 0.08).clamp(0.0, 1.0);
    }
    if (!_live && _alpha <= 0 && _v.abs() < 0.5) {
      _ticker.stop();
      _alpha = 0;
      _v = 0;
    }
    _frame.tick();
  }

  bool _onNotification(ScrollNotification n) {
    if (n.depth != 0 || !n.metrics.hasContentDimensions) return false;
    if (n.metrics.axis != widget.axis) return false;
    if (n is ScrollStartNotification) {
      _lastPixels = n.metrics.pixels;
      _live = true;
      if (!_ticker.isActive) _ticker.start();
    } else if (n is ScrollUpdateNotification) {
      final lp = _lastPixels;
      _lastPixels = n.metrics.pixels;
      if (lp != null) _v = _v * 0.6 + (n.metrics.pixels - lp) * 0.4;
      _live = true;
      _alpha = 1;
      if (!_ticker.isActive) _ticker.start();
    } else if (n is ScrollEndNotification) {
      _live = false;
    }
    return false;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return NotificationListener<ScrollNotification>(
      onNotification: _onNotification,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _frame,
                  builder: (context, _) => CustomPaint(
                    painter: _SwipeStreakPainter(
                      v: _v,
                      alpha: _alpha * (_v.abs() / 26).clamp(0.0, 1.0),
                      axis: widget.axis,
                      color: color,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 风纹 painter：滚动越快线越长越亮；方向取速度符号。
class _SwipeStreakPainter extends CustomPainter {
  _SwipeStreakPainter({
    required this.v,
    required this.alpha,
    required this.axis,
    required this.color,
  });

  final double v;
  final double alpha;
  final Axis axis;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (alpha <= 0.01) return;
    final w = size.width, h = size.height;
    final sign = v.isNegative ? -1.0 : 1.0;
    final speed = v.abs();
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6;
    // 沿滚动轴向的速度线：两排（上下/左右边缘各一排），长度 ∝ 速度
    const rows = 7;
    for (var i = 0; i < rows; i++) {
      final u = (i + 0.5) / rows;
      // 每条线有自己的相位（错落）；长度随速度伸缩
      final phase = math.sin(i * 2.7) * 0.35 + 0.65;
      final len = (22 + speed * 1.4) * phase;
      final lineAlpha = alpha * (0.16 + 0.20 * phase);
      if (axis == Axis.horizontal) {
        final y = h * (0.16 + 0.68 * u);
        // 方向：向页序增大滚（内容左移）→ 线从右往左追
        final cx = w * (0.5 + (i.isEven ? 0.26 : -0.26));
        paint.color = (i.isEven ? color : Colors.white).withValues(alpha: lineAlpha);
        canvas.drawLine(
            Offset(cx - sign * len / 2, y), Offset(cx + sign * len / 2, y), paint);
      } else {
        final x = w * (0.16 + 0.68 * u);
        final cy = h * (0.5 + (i.isEven ? 0.26 : -0.26));
        paint.color = (i.isEven ? color : Colors.white).withValues(alpha: lineAlpha);
        canvas.drawLine(
            Offset(x, cy - sign * len / 2), Offset(x, cy + sign * len / 2), paint);
      }
    }
    // 侧缘辉光：向页序增大滚 → 右缘亮（水平）/下缘亮（垂直）
    final lead = sign > 0 ? 1.0 : 0.0;
    final (glowRect, grad) = axis == Axis.horizontal
        ? (
            Rect.fromLTWH(w - 70, 0, 70, h),
            LinearGradient(
              begin: Alignment.centerRight,
              end: Alignment.centerLeft,
              colors: [color.withValues(alpha: 0.20 * alpha), color.withValues(alpha: 0)],
            )
          )
        : (
            Rect.fromLTWH(0, h - 70, w, 70),
            LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [color.withValues(alpha: 0.18 * alpha), color.withValues(alpha: 0)],
            )
          );
    if (lead > 0) {
      canvas.drawRect(glowRect, Paint()..shader = grad.createShader(glowRect));
    }
    final (glowRect2, grad2) = axis == Axis.horizontal
        ? (
            Rect.fromLTWH(0, 0, 70, h),
            LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [color.withValues(alpha: 0.20 * alpha), color.withValues(alpha: 0)],
            )
          )
        : (
            Rect.fromLTWH(0, 0, w, 70),
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color.withValues(alpha: 0.18 * alpha), color.withValues(alpha: 0)],
            )
          );
    if (lead == 0) {
      canvas.drawRect(glowRect2, Paint()..shader = grad2.createShader(glowRect2));
    }
  }

  @override
  bool shouldRepaint(_SwipeStreakPainter old) =>
      old.v != v || old.alpha != alpha || old.color != color;
}

/// 全局滑动反馈（复测 #5）：挂 MaterialApp.builder —— **原生指针级**
/// （Listener，不进手势竞技场，不被轮播/滚动/Drawer 抢走），任何页面、
/// 任何手势区域滑动都有可感知反馈，不依赖特定滚动组件：
/// ① 跟手光轨——指尖拖过留下一串发光粒子（速度越快越长越亮）；
/// ② 边缘辉光——指尖靠近屏幕四缘时对应边缘点亮（越近越亮，速度加成）；
/// ③ 触觉——每滑过 ~56px 一次 selectionClick（≥80ms 门限防连震）；
/// ④ 惯性消散——松手后光轨按松手速度漂移衰减，~0.45s 淡出（惯性回弹的可视化）。
/// 事件全部透传（translucent + IgnorePointer 画层），零拦截。
class TouchGlowScope extends StatefulWidget {
  const TouchGlowScope({super.key, required this.child, this.color});

  final Widget child;

  /// 光轨主色；null = 电青（全局科技蓝点缀色，三平台深底上均可读）。
  final Color? color;

  @override
  State<TouchGlowScope> createState() => _TouchGlowScopeState();
}

class _GlowPoint {
  _GlowPoint(this.pos, this.speed, this.born);
  Offset pos; // 惯性漂移时会平移
  final double speed; // 采样时的瞬时速度（逻辑 px/s）
  final double born; // Stopwatch 秒
}

class _GlowTrail {
  final List<_GlowPoint> points = [];
  Offset velocity = Offset.zero;
  Offset lastPos = Offset.zero;
  Duration lastMoveTime = Duration.zero;
  double travel = 0; // 累计位移（触觉分节用）
  bool released = false;
  double releasedAt = 0;
}

class _TouchGlowScopeState extends State<TouchGlowScope>
    with SingleTickerProviderStateMixin {
  static const _trailLife = 0.45; // 单点寿命（s）
  static const _hapticEvery = 56.0; // 每滑过多少 px 震一下
  static const _hapticGap = Duration(milliseconds: 80);
  static const _maxTrails = 3; // 并发指针上限（多余忽略，成本有界）

  late final Ticker _ticker = createTicker(_tick);
  final Stopwatch _clock = Stopwatch()..start();
  final _FrameClock _frame = _FrameClock();
  final Map<int, _GlowTrail> _trails = {};
  Duration _lastHapticAt = Duration.zero;

  void _onDown(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch) return;
    if (_trails.length >= _maxTrails) return;
    _trails[e.pointer] = _GlowTrail()
      ..lastPos = e.localPosition
      ..lastMoveTime = _clock.elapsed;
    if (!_ticker.isActive) _ticker.start();
  }

  void _onMove(PointerMoveEvent e) {
    final t = _trails[e.pointer];
    if (t == null || t.released) return;
    final now = _clock.elapsed;
    final dt = (now - t.lastMoveTime).inMicroseconds / 1e6;
    if (dt <= 0) return;
    final d = e.localPosition - t.lastPos;
    final dist = d.distance;
    if (dist < 0.5) return;
    final inst = dist / dt;
    final instV = d / dt; // 速度向量（px/s）
    final mag = instV.distance;
    t.velocity = t.velocity * 0.6 +
        (mag > 6000 ? instV * (6000 / mag) : instV) * 0.4;
    t.travel += dist;
    // 触觉：按累计距离分节，带时间门限
    if (t.travel >= _hapticEvery && now - _lastHapticAt >= _hapticGap) {
      t.travel = 0;
      _lastHapticAt = now;
      HapticFeedback.selectionClick();
    }
    // 采样：间距 ≥6px 才记点（trail 上限 28，丢最老）
    final last = t.points.isEmpty ? null : t.points.last;
    if (last == null || (last.pos - e.localPosition).distance >= 6) {
      t.points.add(_GlowPoint(e.localPosition, inst, now.inMicroseconds / 1e6));
      if (t.points.length > 28) t.points.removeAt(0);
    }
    t.lastPos = e.localPosition;
    t.lastMoveTime = now;
  }

  void _onUp(PointerEvent e) {
    final t = _trails[e.pointer];
    if (t == null) return;
    if (e is PointerUpEvent) {
      t
        ..released = true
        ..releasedAt = _clock.elapsedMicroseconds / 1e6;
    } else {
      _trails.remove(e.pointer); // cancel：直接消失
    }
  }

  void _tick(Duration elapsed) {
    final now = _clock.elapsedMicroseconds / 1e6;
    final dt = 1 / 60.0; // 粗粒度即可：只用于惯性漂移积分
    // 惯性漂移 + 寿命淘汰
    for (final t in _trails.values) {
      final shift = t.released ? t.velocity * dt * 0.35 : Offset.zero;
      if (t.released) t.velocity *= 0.90;
      for (final p in t.points) {
        if (shift.distance > 0.05) {
          p.pos = p.pos + shift;
        }
      }
      t.points.removeWhere((p) => now - p.born > _trailLife);
    }
    _trails.removeWhere((_, t) => t.released && now - t.releasedAt > _trailLife + 0.1);
    final visible = _trails.values.any((t) => t.points.isNotEmpty);
    if (!visible) {
      _ticker.stop();
      return;
    }
    setState(() {});
    _frame.tick();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _TouchGlowPainter(
                    trails: _trails,
                    color: widget.color ?? Tech.cyan,
                    clock: _clock,
                    repaint: _trails.isNotEmpty ? _frame : null,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 光轨 painter：拖动期间跟手发光粒子 + 四缘接近辉光；松手后整体随惯性
/// 漂移淡出。纯叠加层，不裁剪不遮挡。
class _TouchGlowPainter extends CustomPainter {
  _TouchGlowPainter({
    required this.trails,
    required this.color,
    required this.clock,
    Listenable? repaint,
  }) : super(repaint: repaint);

  final Map<int, _GlowTrail> trails;
  final Color color;
  final Stopwatch clock;

  static const _life = 0.45;
  static const _edgeBand = 44.0; // 边缘辉光感应带宽

  @override
  void paint(Canvas canvas, Size size) {
    if (trails.isEmpty || size.isEmpty) return;
    final now = clock.elapsedMicroseconds / 1e6;
    // ── 跟手光轨 ──
    for (final t in trails.values) {
      for (final p in t.points) {
        final age = (now - p.born) / _life;
        if (age >= 1) continue;
        final fade = 1 - age;
        final speedN = (p.speed / 1400).clamp(0.0, 1.0); // 速度归一
        final a = (0.20 + 0.60 * speedN) * fade;
        final r = 7 + 13 * speedN;
        final pos = p.pos;
        // 光晕
        canvas.drawCircle(
            pos,
            r,
            Paint()
              ..shader = RadialGradient(colors: [
                color.withValues(alpha: a * 0.55),
                color.withValues(alpha: 0),
              ]).createShader(Rect.fromCircle(center: pos, radius: r)));
        // 核心亮点
        canvas.drawCircle(
            pos,
            1.4 + 1.8 * speedN,
            Paint()..color = Colors.white.withValues(alpha: a));
      }
    }
    // ── 边缘辉光：取最新指针位置，靠近哪一缘亮哪一缘 ──
    _GlowPoint? tip;
    for (final t in trails.values) {
      if (t.points.isEmpty) continue;
      final last = t.points.last;
      if (tip == null || last.born > tip.born) tip = last;
    }
    if (tip != null) {
      final speedN = (tip.speed / 1400).clamp(0.0, 1.0);
      void glow(bool leading, Alignment gBegin, Alignment gEnd, Rect rect) {
        if (!leading) return;
        canvas.drawRect(
            rect,
            Paint()
              ..shader = LinearGradient(
                begin: gBegin,
                end: gEnd,
                colors: [
                  color.withValues(alpha: 0.30 * speedN),
                  color.withValues(alpha: 0),
                ],
              ).createShader(rect));
      }

      final p = tip.pos;
      glow(p.dx < _edgeBand, Alignment.centerLeft, Alignment.centerRight,
          Rect.fromLTWH(0, 0, _edgeBand, size.height));
      glow(p.dx > size.width - _edgeBand, Alignment.centerRight,
          Alignment.centerLeft, Rect.fromLTWH(size.width - _edgeBand, 0, _edgeBand, size.height));
      glow(p.dy < _edgeBand, Alignment.topCenter, Alignment.bottomCenter,
          Rect.fromLTWH(0, 0, size.width, _edgeBand));
      glow(p.dy > size.height - _edgeBand, Alignment.bottomCenter,
          Alignment.topCenter, Rect.fromLTWH(0, size.height - _edgeBand, size.width, _edgeBand));
    }
  }

  @override
  bool shouldRepaint(_TouchGlowPainter old) => true;
}

/// 左缘滑动返回（iOS 同款）：从屏幕左缘 56px 内横向拖动 → 页面跟手位移 +
/// 触发瞬间轻触觉，松手超过 1/3 宽或高速甩出 → pop，否则弹回。
///
/// 复测 #2 根因修复：旧实现用 GestureDetector 的 onHorizontalDrag* ——
/// 手势竞技场里会被页面内部的横向手势（轮播/Drawer 边缘拖拽）抢走，
/// 用户完全无感。现在改为**原始指针跟踪**（Listener，不参与竞技场）：
/// 自判「横向位移显著大于纵向」才激活，纵向滚动完全不受影响。
class SwipeBackScope extends StatefulWidget {
  const SwipeBackScope({super.key, required this.child, this.enabled = true});

  final Widget child;

  /// false 时禁用（根路由/无返回目标的页面）。
  final bool enabled;

  @override
  State<SwipeBackScope> createState() => _SwipeBackScopeState();
}

class _SwipeBackScopeState extends State<SwipeBackScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 240))
        ..addListener(() => setState(() {}));
  double _dragDx = 0;
  Offset _start = Offset.zero;
  bool _candidate = false; // 指针按住且起手在左缘
  bool _dragging = false;

  /// 复测 #4：松手速度追踪——旧实现 onPointerUp 固定传 0，「快速甩出」分支
  /// 永远不触发，滑动返回只剩拖过 30% 宽一条慢路，体感「无感」。
  final VelocityTracker _tracker = VelocityTracker.withKind(ui.PointerDeviceKind.touch);

  static const _edgeZone = 56.0;
  static const _activateDx = 14.0;

  bool _canPop() {
    final route = ModalRoute.of(context);
    return route != null && route.isFirst == false && Navigator.of(context).canPop();
  }

  void _onDown(PointerDownEvent e) {
    if (!widget.enabled || !_canPop()) return;
    _candidate = e.localPosition.dx <= _edgeZone;
    if (_candidate) {
      _start = e.localPosition;
      _tracker.addPosition(e.timeStamp, e.position);
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (_dragging) {
      _tracker.addPosition(e.timeStamp, e.position);
      _applyDrag(e);
      return;
    }
    if (!_candidate) return;
    final dx = e.localPosition.dx - _start.dx;
    final dy = e.localPosition.dy - _start.dy;
    if (dy.abs() > dx.abs() * 1.2 && dy.abs() > 12) {
      // 纵向意图 → 放弃（让列表滚动）
      _candidate = false;
      return;
    }
    if (dx > _activateDx) {
      _dragging = true;
      HapticFeedback.lightImpact();
      _applyDrag(e);
    }
  }

  void _applyDrag(PointerMoveEvent e) {
    final inset = _edgeZone - _start.dx; // 起手越靠内，位移起步越靠后
    setState(() {
      _dragDx = math.max(0, e.localPosition.dx - _start.dx + inset);
    });
  }

  void _finish(double velocityDx) {
    if (!_dragging) {
      _candidate = false;
      return;
    }
    _candidate = false;
    _dragging = false;
    final w = MediaQuery.sizeOf(context).width;
    final far = _dragDx > w * 0.30;
    final fast = velocityDx > 900 && _dragDx > 24;
    if (far || fast) {
      HapticFeedback.mediumImpact();
      _c.forward(from: (_dragDx / w).clamp(0.0, 1.0)).then((_) {
        if (mounted && _canPop()) Navigator.of(context).maybePop();
        _c.reset();
        setState(() => _dragDx = 0);
      });
    } else {
      _c.reverse(from: (_dragDx / w).clamp(0.0, 1.0)).then((_) {
        if (mounted) setState(() => _dragDx = 0);
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget child = widget.child;
    final dx = _dragging ? _dragDx : _c.value * MediaQuery.sizeOf(context).width;
    if (widget.enabled && dx > 0.5) {
      child = Transform.translate(
        offset: Offset(dx, 0),
        child: DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 24,
                offset: const Offset(-8, 0),
              ),
            ],
          ),
          child: child,
        ),
      );
    }
    if (!widget.enabled) return child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: (e) {
        final v = _tracker.getVelocity().pixelsPerSecond.dx;
        _finish(_dragging ? v : 0);
      },
      onPointerCancel: (e) {
        if (_dragging) {
          _dragging = false;
          _candidate = false;
          _c.reverse(from: (_dragDx / MediaQuery.sizeOf(context).width).clamp(0.0, 1.0));
        }
        _candidate = false;
      },
      child: child,
    );
  }
}


enum PageMotion {
  /// 通用：从右滑入。
  slide,

  /// DSH：鲸鱼上浮——自下而上升起 + 微放大。
  rise,

  /// VCP：光圈放大。
  zoom,

  /// ZCode：穿黑而至——纯淡入 + 轻微收缩。
  drift,

  /// Antigravity：失重下落 + 回弹。
  drop,
}

/// 推入页面（带平台专属转场 + 左缘滑动返回手势）。
Future<T?> pushPage<T>(
  BuildContext context,
  Widget page, {
  PageMotion motion = PageMotion.slide,
  bool opaque = true,
  bool swipeBack = true,
}) {
  return Navigator.of(context, rootNavigator: true).push<T>(PageRouteBuilder(
    opaque: opaque,
    barrierColor: null,
    transitionDuration: const Duration(milliseconds: 460),
    reverseTransitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (_, _, _) =>
        swipeBack ? SwipeBackScope(child: page) : page,
    transitionsBuilder: (context, anim, _, child) {
      final t = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      Widget fade({double from = 0}) =>
          FadeTransition(opacity: Tween<double>(begin: from, end: 1).animate(t), child: child);
      switch (motion) {
        case PageMotion.slide:
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(t),
            child: fade(),
          );
        case PageMotion.rise:
          return FadeTransition(
            opacity: Tween<double>(begin: 0, end: 1).animate(t),
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.32), end: Offset.zero).animate(t),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.94, end: 1).animate(t),
                child: child,
              ),
            ),
          );
        case PageMotion.zoom:
          return FadeTransition(
            opacity: t,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.86, end: 1).animate(t),
              child: child,
            ),
          );
        case PageMotion.drift:
          return FadeTransition(
            opacity: t,
            child: ScaleTransition(
              scale: Tween<double>(begin: 1.05, end: 1).animate(t),
              child: child,
            ),
          );
        case PageMotion.drop:
          return FadeTransition(
            opacity: t,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, -0.26), end: Offset.zero)
                  .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic)),
              child: child,
            ),
          );
      }
    },
  ));
}

/// 「被覆盖页」的视差：当上方推入新页面时，本页后退、缩小、变暗。
/// 包在页面根内容外即可（监听所在路由的 secondaryAnimation）。
class ParallaxUnderlay extends StatelessWidget {
  const ParallaxUnderlay({super.key, required this.child, this.axis = Axis.horizontal});

  final Widget child;
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final secondary = route?.secondaryAnimation;
    if (secondary == null) return child;
    return AnimatedBuilder(
      animation: secondary,
      builder: (context, _) {
        final v = Curves.easeOutCubic.transform(secondary.value);
        final dx = axis == Axis.horizontal ? -0.22 * v : 0.0;
        final dy = axis == Axis.vertical ? 0.06 * v : 0.0;
        return Transform.translate(
          offset: Offset(dx * MediaQuery.sizeOf(context).width, dy * MediaQuery.sizeOf(context).height),
          child: Transform.scale(
            scale: 1 - 0.05 * v,
            child: ColorFiltered(
              colorFilter: ColorFilter.mode(
                Colors.black.withValues(alpha: 0.55 * v),
                BlendMode.srcATop,
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 按压回弹
// ═══════════════════════════════════════════════════════════════════════════

class BouncyPress extends StatefulWidget {
  const BouncyPress({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.95,
    this.enabled = true,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool enabled;
  final HitTestBehavior behavior;

  @override
  State<BouncyPress> createState() => _BouncyPressState();
}

class _BouncyPressState extends State<BouncyPress> {
  bool _down = false;

  void _set(bool v) => setState(() => _down = v);

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && (widget.onTap != null || widget.onLongPress != null);
    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: enabled ? widget.onTap : null,
      onLongPress: enabled ? widget.onLongPress : null,
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: Duration(milliseconds: _down ? 70 : 340),
        curve: _down ? Curves.easeOut : Curves.elasticOut,
        child: widget.child,
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 材质：暗色玻璃面板 / 霓虹按钮 / 辉光文字
// ═══════════════════════════════════════════════════════════════════════════

class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.tint,
    this.radius = 18,
    this.blur = false,
    this.onTap,
    this.onLongPress,
    this.glow,
    this.fill,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// 平台主色（渐变淡染 + 发光）。
  final Color? tint;
  final double radius;

  /// true = 真磨砂（仅 chrome/sheet 级使用，长列表内不要开）。
  final bool blur;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 外发光色（默认取 tint）。
  final Color? glow;

  /// 覆盖填充色。
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final t = tint;
    final decoration = BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      gradient: t == null
          ? null
          : LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [t.withValues(alpha: 0.17), t.withValues(alpha: 0.03)],
            ),
      color: t == null ? (fill ?? Colors.white.withValues(alpha: Tech.glassFill)) : fill,
      border: Border.all(color: Colors.white.withValues(alpha: Tech.glassStroke), width: 0.8),
      boxShadow: [
        BoxShadow(
          color: (glow ?? t ?? Colors.black).withValues(alpha: t == null ? 0.28 : 0.22),
          blurRadius: 22,
          offset: const Offset(0, 8),
        ),
      ],
    );
    final content = Padding(padding: padding ?? EdgeInsets.zero, child: child);
    final radii = BorderRadius.circular(radius);
    final Widget panel = blur
        ? ClipRRect(
            borderRadius: radii,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: Tech.blurChrome, sigmaY: Tech.blurChrome),
              child: DecoratedBox(decoration: decoration, child: content),
            ),
          )
        : ClipRRect(
            borderRadius: radii,
            child: DecoratedBox(decoration: decoration, child: content),
          );
    final interactive = (onTap == null && onLongPress == null)
        ? panel
        : BouncyPress(onTap: onTap, onLongPress: onLongPress, child: panel);
    return margin == null ? interactive : Padding(padding: margin!, child: interactive);
  }
}

/// 霓虹渐变按钮。
class GlowButton extends StatelessWidget {
  const GlowButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.color,
    this.expand = false,
    this.busy = false,
    this.outlined = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final Color? color;
  final bool expand;
  final bool busy;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    final enabled = onPressed != null && !busy;
    final core = Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: outlined
            ? null
            : LinearGradient(colors: [c, Color.lerp(c, Colors.white, 0.28)!]),
        color: outlined ? c.withValues(alpha: 0.08) : null,
        border: outlined ? Border.all(color: c.withValues(alpha: 0.55), width: 1) : null,
        boxShadow: outlined
            ? null
            : [BoxShadow(color: c.withValues(alpha: enabled ? 0.45 : 0.12), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (busy)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Tech.ink),
            )
          else if (icon != null) ...[
            Icon(icon, size: 18, color: outlined ? c : const Color(0xFF03101F)),
            const SizedBox(width: 8),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: enabled
                  ? (outlined ? c : const Color(0xFF03101F))
                  : Tech.inkDim,
            ),
          ),
        ],
      ),
    );
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: BouncyPress(
        onTap: enabled ? onPressed : null,
        child: expand ? SizedBox(width: double.infinity, child: core) : core,
      ),
    );
  }
}

/// 辉光文字样式。
TextStyle glowText(Color glow, {double size = 14, FontWeight weight = FontWeight.w700}) =>
    TextStyle(
      color: Tech.ink,
      fontSize: size,
      fontWeight: weight,
      shadows: [
        Shadow(color: glow.withValues(alpha: 0.75), blurRadius: 14),
        Shadow(color: glow.withValues(alpha: 0.35), blurRadius: 28),
      ],
    );
