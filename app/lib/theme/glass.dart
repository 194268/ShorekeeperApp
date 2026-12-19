import 'dart:ui';

import 'package:flutter/material.dart';

export 'ocean_tokens.dart' show OceanThemeX;
import 'ocean_tokens.dart';

/// 玻璃表面 —— 继承 dsh-Go 铁律：只有 chrome/sheet 真模糊，card/pill 用半透明填充
/// （长列表性能关键）。色值向蓝绿偏移。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.margin = EdgeInsets.zero,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.accent,
  });

  final Widget child;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fill = theme.brightness == Brightness.light
        ? Colors.white.withValues(alpha: OceanTokens.glassCardFillLight)
        : Colors.white.withValues(alpha: OceanTokens.glassCardFillDark);
    final hairline = theme.brightness == Brightness.light
        ? OceanTokens.inkLight.withValues(alpha: OceanTokens.hairlineAlpha)
        : Colors.white.withValues(alpha: OceanTokens.hairlineAlphaDark);
    final a = accent ?? theme.oceanAccent;
    return Padding(
      padding: margin,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: _radius,
          child: Container(
            decoration: BoxDecoration(
              color: fill,
              borderRadius: _radius,
              border: Border.all(color: hairline, width: 0.5),
              boxShadow: [
                BoxShadow(
                  color: theme.brightness == Brightness.light
                      ? Colors.black.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.25),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: _radius,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(child: Padding(padding: padding, child: child)),
                  // 底部渐变细线 —— "数据在流"暗示
                  Container(
                    height: 2,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          a.withValues(alpha: 0.0),
                          a.withValues(alpha: 0.55),
                          a.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _radius = BorderRadius.all(Radius.circular(18));
}

/// 磨砂玻璃 chrome（顶栏/悬浮条）—— dsh-Go 铁律：只有 chrome/sheet 真模糊
/// （card/pill 半透明填充保滚动性能）。
class GlassChrome extends StatelessWidget {
  const GlassChrome({super.key, this.child, this.padding});

  final Widget? child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final light = theme.brightness == Brightness.light;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(
            sigmaX: OceanTokens.glassBlurLight,
            sigmaY: OceanTokens.glassBlurLight),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: light
                ? Colors.white.withValues(alpha: OceanTokens.glassChromeFillLight)
                : OceanTokens.bgTopDark.withValues(
                    alpha: OceanTokens.glassChromeFillDark),
            border: Border(
              bottom: BorderSide(
                color: light
                    ? OceanTokens.inkLight.withValues(alpha: OceanTokens.hairlineAlpha)
                    : Colors.white.withValues(alpha: OceanTokens.hairlineAlphaDark),
                width: 0.5,
              ),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 连接状态胶囊指示。
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.state, this.label});

  /// connected | connecting | disconnected | reconnecting
  final String state;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (color, text, pulse) = switch (state) {
      'connected' => (OceanTokens.stateConnected, '已连接', false),
      'connecting' => (OceanTokens.stateConnecting, '连接中', true),
      'reconnecting' => (OceanTokens.stateConnecting, '重连中', true),
      _ => (OceanTokens.stateBroken, '断开', false),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PulseDot(color: color, pulse: pulse),
          const SizedBox(width: 6),
          Text(
            label ?? text,
            style: theme.textTheme.labelSmall?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _PulseDot extends StatefulWidget {
  const _PulseDot({required this.color, required this.pulse});
  final Color color;
  final bool pulse;

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void initState() {
    super.initState();
    if (widget.pulse) _c.repeat();
  }

  @override
  void didUpdateWidget(_PulseDot old) {
    super.didUpdateWidget(old);
    widget.pulse ? _c.repeat() : _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = widget.pulse ? _c.value : 0.0;
        return SizedBox(
          width: 10,
          height: 10,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.pulse)
                Container(
                  width: 10 + 8 * t,
                  height: 10 + 8 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: 0.25 * (1 - t)),
                  ),
                ),
              Container(
                width: 8,
                height: 8,
                decoration:
                    BoxDecoration(shape: BoxShape.circle, color: widget.color),
              ),
            ],
          ),
        );
      },
    );
  }
}
