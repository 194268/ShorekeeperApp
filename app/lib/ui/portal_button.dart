import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'mascots.dart';

import '../design/effects.dart';
import '../design/tech_theme.dart';

/// 「回时空交汇处」按钮 —— 每个平台页面的返航入口（代替跨平台侧边栏）。
///
/// 图标是一个微缩的三球轨道（三平台在首页交汇的意象），按下有回弹。
class PortalButton extends StatelessWidget {
  const PortalButton({super.key, this.color, this.tooltip = '回时空交汇处', this.size = 40});

  final Color? color;
  final String tooltip;
  final double size;

  void _goHome(BuildContext context) {
    final nav = Navigator.of(context, rootNavigator: true);
    nav.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Tooltip(
      message: tooltip,
      child: BouncyPress(
        scale: 0.88,
        onTap: () => _goHome(context),
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(painter: _PortalIconPainter(c)),
        ),
      ),
    );
  }
}

class _PortalIconPainter extends CustomPainter {
  _PortalIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.34;
    final stroke = Paint()
      ..color = color.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..isAntiAlias = true;
    // 两条交叉轨道环
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-0.6);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: r * 2.5, height: r * 1.2), stroke);
    canvas.rotate(1.2);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: r * 2.5, height: r * 1.2), stroke);
    canvas.restore();
    // 中心星 + 三颗小卫星
    canvas.drawCircle(c, r * 0.42, Paint()..color = Tech.ink);
    final glow = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawCircle(c, r * 0.6, glow);
    final sats = [Offset(r * 1.25, -r * 0.18), Offset(-r * 0.95, r * 0.55), Offset(r * 0.2, -r * 0.95)];
    for (var i = 0; i < sats.length; i++) {
      canvas.drawCircle(c + sats[i], r * 0.2, Paint()..color = color.withValues(alpha: 0.95 - i * 0.2));
    }
  }

  @override
  bool shouldRepaint(_PortalIconPainter old) => old.color != color;
}

/// 平台页顶栏的通用外壳：左「返航」+ 平台徽标/标题 + 右侧动作。
class PlatformTopBar extends StatelessWidget {
  const PlatformTopBar({
    super.key,
    required this.title,
    required this.skin,
    this.mascot,
    this.subtitle,
    this.actions = const [],
    this.onTitleTap,
    this.leading,
  });

  final String title;
  final String? subtitle;
  final PlatformSkin skin;
  final Mascot? mascot;
  final List<Widget> actions;
  final VoidCallback? onTitleTap;

  /// 自定义左侧（默认是返航按钮）。
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: Tech.blurChrome, sigmaY: Tech.blurChrome),
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.18),
            border: Border(bottom: BorderSide(color: skin.primary.withValues(alpha: 0.18), width: 0.6)),
          ),
          child: SafeArea(
            bottom: false,
            child: Row(
              children: [
                leading ?? PortalButton(color: skin.accent),
                const SizedBox(width: 8),
                if (mascot != null)
                  MascotView(mascot: mascot!, size: 30, animate: false, primary: skin.primary, accent: skin.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: BouncyPress(
                    scale: 0.97,
                    onTap: onTitleTap,
                    behavior: HitTestBehavior.translucent,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: glowText(skin.glow, size: 16)),
                        if (subtitle != null)
                          Text(subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Tech.inkDim, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
                ...actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
