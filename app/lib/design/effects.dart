import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'tech_theme.dart';

// ═══════════════════════════════════════════════════════════════════════════
// 点击特效：全局涟漪 + 火花（根作用域一次包裹，任何位置的按下都会绽放）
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
  _Ripple(this.center, this.born);
  final Offset center;
  final double born;
}

class _TapRippleScopeState extends State<TapRippleScope>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final List<_Ripple> _ripples = [];
  double _now = 0;

  void _onPointerDown(PointerDownEvent e) {
    _ripples.add(_Ripple(e.localPosition, _now));
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration elapsed) {
    _now = elapsed.inMicroseconds / 1e6;
    _ripples.removeWhere((r) => _now - r.born > _RipplePainter.duration);
    if (_ripples.isEmpty) {
      _ticker.stop();
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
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
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _RipplePainter(_ripples, _now, color),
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
  _RipplePainter(this.ripples, this.now, this.color);

  static const duration = 0.68;

  final List<_Ripple> ripples;
  final double now;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (final r in ripples) {
      final raw = ((now - r.born) / duration).clamp(0.0, 1.0);
      final e = Curves.easeOutCubic.transform(raw);
      final fade = 1 - raw;
      // 扩散环
      canvas.drawCircle(
          r.center,
          8 + 72 * e,
          Paint()
            ..color = color.withValues(alpha: 0.85 * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3 * (1 - raw) + 0.6);
      // 第二道细环（错拍）
      canvas.drawCircle(
          r.center,
          4 + 46 * Curves.easeOutQuad.transform(raw),
          Paint()
            ..color = Colors.white.withValues(alpha: 0.55 * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1);
      // 柔光填充
      canvas.drawCircle(
          r.center,
          40 * e,
          Paint()
            ..shader = RadialGradient(colors: [
              Colors.white.withValues(alpha: 0.16 * fade),
              color.withValues(alpha: 0),
            ]).createShader(Rect.fromCircle(center: r.center, radius: 44)));
      // 火花
      for (var i = 0; i < 6; i++) {
        final angle = i * math.pi / 3 + raw * 0.7;
        final d = 12 + 50 * e;
        canvas.drawCircle(
            Offset(r.center.dx + math.cos(angle) * d, r.center.dy + math.sin(angle) * d),
            2.2 * fade + 0.5,
            Paint()..color = color.withValues(alpha: 0.9 * fade));
      }
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) => old.now != now || old.color != color;
}

// ═══════════════════════════════════════════════════════════════════════════
// 滑动特效：页面转场（每个平台一种入场方式）
// ═══════════════════════════════════════════════════════════════════════════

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

/// 推入页面（带平台专属转场）。
Future<T?> pushPage<T>(
  BuildContext context,
  Widget page, {
  PageMotion motion = PageMotion.slide,
  bool opaque = true,
}) {
  return Navigator.of(context, rootNavigator: true).push<T>(PageRouteBuilder(
    opaque: opaque,
    barrierColor: null,
    transitionDuration: const Duration(milliseconds: 460),
    reverseTransitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (_, _, _) => page,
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
