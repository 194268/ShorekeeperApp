import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../design/effects.dart';
import '../design/tech_background.dart';
import '../design/tech_theme.dart';
import '../state/app_controller.dart';
import 'mascots.dart';
import 'platform/ag_shell.dart';
import 'platform/dsh_shell.dart';
import 'platform/settings_shell.dart';
import 'platform/vcp_shell.dart';
import 'platform/zcode_shell.dart';

/// 「时空交汇处」—— App 首页。不是连接页，而是动态的平台选择：
///
/// - 顶部：守岸人头像（VCP 入口），外围环绕旋转的光带与星屑；
/// - 中部：三颗可滑动的立体星球（DSH / ZCode / Antigravity），立体轮播，
///   居中的星球高亮，滑动时整页背景随之换色（背景即状态）；
/// - 底部：小号 Tailscale 跳转 + 设置。
///
/// 点击星球进入该平台自己的界面；各平台内用「返航」按钮回到这里。
class SelectorPage extends StatefulWidget {
  const SelectorPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SelectorPage> createState() => _SelectorPageState();
}

class _SelectorPageState extends State<SelectorPage> {
  final _pages = PageController(viewportFraction: 0.66, initialPage: 0);
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _onPageChanged(int i) => setState(() => _index = i);

  Future<void> _enter(PlatformSkin skin, {AgentSessionSummary? session}) async {
    final context_ = context;
    switch (skin.id) {
      case PlatformId.dsh:
        await pushPage(
            context_,
            DshShell(controller: widget.controller, initialSession: session?.sessionId),
            motion: PageMotion.rise);
      case PlatformId.zcode:
        await pushPage(
            context_,
            ZcodeShell(controller: widget.controller, initialSession: session?.sessionId),
            motion: PageMotion.drift);
      case PlatformId.ag:
        await pushPage(context_, AgShell(controller: widget.controller), motion: PageMotion.drop);
    }
  }

  Future<void> _unifiedSearch() async {
    final hit = await showModalBottomSheet<AgentSessionSummary>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _UnifiedSearchSheet(controller: widget.controller),
    );
    if (hit == null || !mounted) return;
    final skin = switch (hit.platform) {
      AgentPlatform.dsh => PlatformSkin.dsh,
      AgentPlatform.zcode => PlatformSkin.zcode,
      AgentPlatform.antigravity => PlatformSkin.ag,
    };
    await _enter(skin, session: hit);
  }

  @override
  Widget build(BuildContext context) {
    final skin = PlatformSkin.all[_index.clamp(0, PlatformSkin.all.length - 1)];
    return TechBackground(
      skin: skin,
      child: ParallaxUnderlay(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 10),
                _VcpOrb(controller: widget.controller),
                const Spacer(flex: 2),
                Expanded(
                  flex: 11,
                  child: _OrbCarousel(
                    controller: _pages,
                    index: _index,
                    app: widget.controller,
                    onPageChanged: _onPageChanged,
                    onEnter: _enter,
                    onTapSide: (i) => _pages.animateToPage(i,
                        duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic),
                  ),
                ),
                const Spacer(flex: 1),
                const _Hint(),
                const SizedBox(height: 10),
                _BottomBar(controller: widget.controller, onSearch: _unifiedSearch),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 顶部：守岸人头像 + 环绕光带
// ─────────────────────────────────────────────────────────────────────────────

class _VcpOrb extends StatefulWidget {
  const _VcpOrb({required this.controller});

  final AppController controller;

  @override
  State<_VcpOrb> createState() => _VcpOrbState();
}

class _VcpOrbState extends State<_VcpOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 9))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 168,
      height: 158,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 环绕光带（三条不同倾角的旋转轨道 + 奔跑光点）
          RepaintBoundary(
            child: SizedBox.square(
              dimension: 168,
              child: CustomPaint(painter: _OrbitRibbonPainter(t: _c.value, repaint: _c)),
            ),
          ),
          // 头像
          BouncyPress(
            scale: 0.92,
            onTap: () => pushPage(
                context, VcpShell(controller: widget.controller),
                motion: PageMotion.zoom),
            child: Container(
              width: 96,
              height: 96,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const SweepGradient(colors: [
                  Color(0x004FD8FF),
                  Color(0xFF4FD8FF),
                  Color(0xFF8B7CFF),
                  Color(0x004FD8FF),
                ]),
                boxShadow: [
                  BoxShadow(color: Tech.cyan.withValues(alpha: 0.45), blurRadius: 26, spreadRadius: 2),
                ],
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/img/shorekeeper_avatar.png',
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
          // 标签
          Positioned(
            bottom: 0,
            child: Text('守岸人 · VCP', style: glowText(Tech.cyan, size: 12, weight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

class _OrbitRibbonPainter extends CustomPainter {
  _OrbitRibbonPainter({required this.t, required Listenable repaint}) : super(repaint: repaint);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final tau = math.pi * 2;
    // 底部柔光
    canvas.drawCircle(
        c,
        size.width * 0.46,
        Paint()
          ..shader = RadialGradient(colors: [
            Tech.cyan.withValues(alpha: 0.16),
            Tech.cyan.withValues(alpha: 0),
          ]).createShader(Rect.fromCircle(center: c, radius: size.width * 0.46)));
    const orbits = [
      (0.86, 0.36, 0.0, 1.0),
      (0.92, 0.30, 1.2, -0.7),
      (0.80, 0.44, -0.9, 1.4),
    ];
    for (var i = 0; i < orbits.length; i++) {
      final (w, h, tilt, speed) = orbits[i];
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(tilt + math.sin(t * tau + i) * 0.08);
      final rect = Rect.fromCenter(center: Offset.zero, width: size.width * w, height: size.width * h);
      // 光带：扫掠渐变的描边环
      canvas.drawOval(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2
            ..shader = SweepGradient(
              startAngle: 0,
              endAngle: tau,
              transform: GradientRotation(t * tau * speed + i * 2.1),
              colors: [
                Tech.cyan.withValues(alpha: 0),
                Tech.cyan.withValues(alpha: 0.9),
                const Color(0xFF8B7CFF).withValues(alpha: 0.7),
                Tech.cyan.withValues(alpha: 0),
                Tech.cyan.withValues(alpha: 0),
              ],
              stops: const [0, 0.18, 0.36, 0.6, 1],
            ).createShader(rect));
      // 奔跑光点
      final a = t * tau * speed + i * 2.1 + 0.18;
      canvas.drawCircle(
          Offset(math.cos(a) * rect.width / 2, math.sin(a) * rect.height / 2),
          2.6,
          Paint()..color = Colors.white);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_OrbitRibbonPainter old) => old.t != t;
}

// ─────────────────────────────────────────────────────────────────────────────
// 中部：立体星球轮播
// ─────────────────────────────────────────────────────────────────────────────

class _OrbCarousel extends StatelessWidget {
  const _OrbCarousel({
    required this.controller,
    required this.index,
    required this.app,
    required this.onPageChanged,
    required this.onEnter,
    required this.onTapSide,
  });

  final PageController controller;
  final int index;
  final AppController app;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<PlatformSkin> onEnter;
  final ValueChanged<int> onTapSide;

  @override
  Widget build(BuildContext context) {
    return PageView.builder(
      controller: controller,
      itemCount: PlatformSkin.all.length,
      physics: const BouncingScrollPhysics(),
      onPageChanged: onPageChanged,
      itemBuilder: (context, i) {
        return AnimatedBuilder(
          animation: controller,
          builder: (context, child) {
            double page;
            try {
              page = controller.page ?? index.toDouble();
            } catch (_) {
              page = index.toDouble();
            }
            final off = (page - i).clamp(-1.4, 1.4);
            final f = off.clamp(-1.0, 1.0);
            final perspective = Matrix4.identity()
              ..setEntry(3, 2, 0.0014)
              ..translate(f * MediaQuery.sizeOf(context).width * 0.05)
              ..rotateY(-f * 0.95)
              ..rotateX(f.abs() * 0.08)
              ..scale(1 - 0.17 * f.abs());
            return Transform(
              alignment: Alignment.center,
              transform: perspective,
              child: Opacity(
                opacity: (1 - 0.6 * f.abs()).clamp(0.0, 1.0),
                child: child,
              ),
            );
          },
          child: _PlatformOrb(
            skin: PlatformSkin.all[i],
            app: app,
            centered: i == index,
            onTap: () => i == index ? onEnter(PlatformSkin.all[i]) : onTapSide(i),
          ),
        );
      },
    );
  }
}

class _PlatformOrb extends StatefulWidget {
  const _PlatformOrb({
    required this.skin,
    required this.app,
    required this.centered,
    required this.onTap,
  });

  final PlatformSkin skin;
  final AppController app;
  final bool centered;
  final VoidCallback onTap;

  @override
  State<_PlatformOrb> createState() => _PlatformOrbState();
}

class _PlatformOrbState extends State<_PlatformOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 5))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Mascot get _mascot => switch (widget.skin.id) {
        PlatformId.dsh => Mascot.whale,
        PlatformId.zcode => Mascot.catfox,
        PlatformId.ag => Mascot.hachimi,
      };

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 星球直径随可用高度收缩（矮屏/小窗不溢出；星环 d+44 + 标题/标签/状态/边距 ≈ 176px）
        final cap = constraints.maxHeight.isFinite
            ? math.max(96.0, constraints.maxHeight - 176)
            : widget.centered ? 208.0 : 176.0;
        final d = math.min(widget.centered ? 208.0 : 176.0, cap);
        return _buildOrb(skin, d);
      },
    );
  }

  Widget _buildOrb(PlatformSkin skin, double d) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final bob = math.sin(_c.value * math.pi * 2) * 7;
        final status = _statusLine(widget.skin.id);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.translate(
              offset: Offset(0, bob),
              child: SizedBox(
                width: d + 44,
                height: d + 44,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // 星环（倾斜，随时间旋转）
                    CustomPaint(
                      size: Size.square(d + 44),
                      painter: _PlanetRingPainter(
                        t: _c.value,
                        color: skin.accent,
                        repaint: _c,
                      ),
                    ),
                    // 星球本体
                    BouncyPress(
                      scale: 0.93,
                      onTap: widget.onTap,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeOutCubic,
                        width: d,
                        height: d,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            center: const Alignment(-0.38, -0.42),
                            radius: 1.05,
                            colors: [
                              Color.lerp(skin.primary, Colors.white, 0.55)!,
                              skin.primary,
                              Color.lerp(skin.primary, Colors.black, 0.62)!,
                            ],
                            stops: const [0, 0.42, 1],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: skin.glow.withValues(alpha: widget.centered ? 0.62 : 0.28),
                              blurRadius: widget.centered ? 46 : 26,
                              spreadRadius: 4,
                            ),
                          ],
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // 表面流纹（球面数据流）
                            ClipOval(
                              child: CustomPaint(
                                size: Size.square(d),
                                painter: _SphereFlowPainter(t: _c.value, color: skin.accent, repaint: _c),
                              ),
                            ),
                            // 顶部高光
                            Positioned(
                              top: d * 0.11,
                              left: d * 0.19,
                              child: Container(
                                width: d * 0.34,
                                height: d * 0.16,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: RadialGradient(colors: [
                                    Colors.white.withValues(alpha: 0.55),
                                    Colors.white.withValues(alpha: 0),
                                  ]),
                                ),
                              ),
                            ),
                            MascotView(
                              mascot: _mascot,
                              size: d * 0.66,
                              primary: skin.primary,
                              accent: skin.accent,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(skin.title,
                style: glowText(skin.glow, size: widget.centered ? 24 : 20, weight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              skin.tagline,
              style: TextStyle(color: widget.centered ? Tech.inkDim : Tech.inkFaint, fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            _StatusChip(status: status, color: skin),
          ],
        );
      },
    );
  }

  (String label, _StatusKind kind, String? detail) _statusLine(PlatformId id) {
    AdapterStatus s;
    switch (id) {
      case PlatformId.dsh:
        s = widget.app.dsh.status.value;
      case PlatformId.zcode:
        s = widget.app.zcode.status.value;
      case PlatformId.ag:
        s = widget.app.antigravity.status.value;
    }
    final kind = switch (s.link) {
      LinkState.connected => _StatusKind.online,
      LinkState.connecting || LinkState.reconnecting => _StatusKind.busy,
      LinkState.disconnected => s.auth == AuthState.unauthenticated ? _StatusKind.off : _StatusKind.idle,
    };
    final detail = switch (id) {
      PlatformId.dsh => widget.app.dsh.currentEndpoint == null ? '首次进入填写地址' : null,
      PlatformId.zcode => widget.app.zcode.hasJwt ? '已登录 z.ai' : '待登录 / 配对',
      PlatformId.ag => widget.app.antigravity.hasInstance ? '已配对实例' : '待配对实例',
    };
    return (kind.label, kind, detail);
  }
}

enum _StatusKind {
  online('已连接'),
  busy('连接中'),
  idle('未连接'),
  off('未配置');

  const _StatusKind(this.label);
  final String label;
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status, required this.color});

  final (String label, _StatusKind kind, String? detail) status;
  final PlatformSkin color;

  @override
  Widget build(BuildContext context) {
    final c = switch (status.$2) {
      _StatusKind.online => Tech.ok,
      _StatusKind.busy => Tech.warn,
      _StatusKind.idle => Tech.bad,
      _StatusKind.off => Tech.inkFaint,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: c.withValues(alpha: 0.12),
        border: Border.all(color: c.withValues(alpha: 0.45), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PulseDot(color: c, pulse: status.$2 == _StatusKind.busy),
          const SizedBox(width: 7),
          Text(
            status.$3 == null ? status.$1 : '${status.$1} · ${status.$3}',
            style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600),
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
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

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
          width: 18,
          height: 18,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.pulse)
                Container(
                  width: 8 + 10 * t,
                  height: 8 + 10 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: 0.3 * (1 - t)),
                  ),
                ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 星球外的倾斜星环（渐隐渐现的旋转光环）。
class _PlanetRingPainter extends CustomPainter {
  _PlanetRingPainter({required this.t, required this.color, required Listenable repaint})
      : super(repaint: repaint);

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final tau = math.pi * 2;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-0.42 + math.sin(t * tau) * 0.05);
    final rect = Rect.fromCenter(center: Offset.zero, width: size.width * 0.98, height: size.width * 0.36);
    canvas.drawOval(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..shader = SweepGradient(
            startAngle: 0,
            endAngle: tau,
            transform: GradientRotation(t * tau * 1.3),
            colors: [
              color.withValues(alpha: 0.05),
              color.withValues(alpha: 0.9),
              color.withValues(alpha: 0.05),
              color.withValues(alpha: 0.5),
              color.withValues(alpha: 0.05),
            ],
          ).createShader(rect));
    // 环上卫星
    final a = t * tau * 1.3;
    canvas.drawCircle(
        Offset(math.cos(a) * rect.width / 2, math.sin(a) * rect.height / 2),
        3.2,
        Paint()..color = Colors.white.withValues(alpha: 0.95));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlanetRingPainter old) => old.t != t || old.color != color;
}

/// 球面流动纹理（横向数据流线随时间平移，裁剪在球内）。
class _SphereFlowPainter extends CustomPainter {
  _SphereFlowPainter({required this.t, required this.color, required Listenable repaint})
      : super(repaint: repaint);

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final tau = math.pi * 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..isAntiAlias = true;
    // 纬线（弯成球面的横线），上下平移制造自转感
    for (var i = 0; i < 7; i++) {
      final v = ((i / 7) + t * 0.08) % 1.0;
      final y = size.height * (0.12 + v * 0.76);
      final bow = math.cos(v * math.pi - math.pi / 2);
      final path = Path()
        ..moveTo(0, y)
        ..quadraticBezierTo(size.width / 2, y + bow * size.height * 0.10, size.width, y);
      paint.color = color.withValues(alpha: 0.16 * math.sin(v * math.pi) + 0.03);
      canvas.drawPath(path, paint);
    }
    // 经线光点（奔跑的光包）
    for (var i = 0; i < 3; i++) {
      final u = (t * (0.22 + i * 0.07) + i * 0.33) % 1.0;
      final y = size.height * (0.2 + i * 0.28);
      final x = size.width * u;
      paint.color = Colors.white.withValues(alpha: 0.7 * math.sin(u * math.pi));
      paint.strokeWidth = 2.0;
      canvas.drawLine(Offset(x - 10, y + 2), Offset(x, y), paint);
      paint.strokeWidth = 1.2;
    }
    canvas.drawCircle(size.center(Offset.zero), size.width / 2 - 0.6,
        Paint()..color = Colors.white.withValues(alpha: 0.10)..style = PaintingStyle.stroke..strokeWidth = 1.2);
  }

  @override
  bool shouldRepaint(_SphereFlowPainter old) => old.t != t || old.color != color;
}

// ─────────────────────────────────────────────────────────────────────────────
// 底部
// ─────────────────────────────────────────────────────────────────────────────

class _Hint extends StatelessWidget {
  const _Hint();

  @override
  Widget build(BuildContext context) {
    return Text(
      '时空交汇处  ·  ‹ 滑动选择 · 点击进入 ›',
      textAlign: TextAlign.center,
      style: TextStyle(
        color: Tech.inkFaint.withValues(alpha: 0.9),
        fontSize: 11.5,
        letterSpacing: 1.2,
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.controller, required this.onSearch});

  final AppController controller;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // 小号 Tailscale 跳转
        _MiniPill(
          icon: Icons.lan_outlined,
          label: 'Tailscale',
          onTap: () async {
            final r = await controller.guard.launchTailscale();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(
                  content: Text(r.startsWith('launched:')
                      ? '已拉起 Tailscale · 连上后回到守岸人'
                      : '未检测到 Tailscale，请先安装')));
          },
        ),
        const SizedBox(width: 10),
        _MiniPill(
          icon: Icons.manage_search_rounded,
          label: '搜索',
          onTap: onSearch,
        ),
        const SizedBox(width: 10),
        _MiniPill(
          icon: Icons.settings_outlined,
          label: '设置',
          onTap: () => pushPage(context, SettingsShell(controller: controller)),
        ),
      ],
    );
  }
}

class _MiniPill extends StatelessWidget {
  const _MiniPill({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return BouncyPress(
      scale: 0.92,
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: Colors.white.withValues(alpha: 0.06),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: Tech.cyan),
            const SizedBox(width: 6),
            Text(label,
                style: const TextStyle(color: Tech.inkDim, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 统一会话搜索（P2 遗留项收口）：跨平台合并列表 + 本地过滤 → 深链进入对应 Shell
// ─────────────────────────────────────────────────────────────────────────────

class _UnifiedSearchSheet extends StatefulWidget {
  const _UnifiedSearchSheet({required this.controller});

  final AppController controller;

  @override
  State<_UnifiedSearchSheet> createState() => _UnifiedSearchSheetState();
}

class _UnifiedSearchSheetState extends State<_UnifiedSearchSheet> {
  String _q = '';

  @override
  void initState() {
    super.initState();
    widget.controller.refreshSessions();
  }

  @override
  Widget build(BuildContext context) {
    final hits = _filter();
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        color: Color(0xF70A1730),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 4,
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              color: Colors.white.withValues(alpha: 0.2),
            ),
          ),
          TextField(
            autofocus: true,
            style: const TextStyle(color: Tech.ink, fontSize: 14),
            decoration: InputDecoration(
              hintText: '跨平台搜索会话…',
              prefixIcon: const Icon(Icons.manage_search_rounded, size: 19),
              isDense: true,
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.06),
            ),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: AnimatedBuilder(
              animation: widget.controller,
              builder: (context, _) {
                if (widget.controller.loadingSessions && widget.controller.sessions.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: SizedBox(width: 22, height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2)),
                    ),
                  );
                }
                return ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    for (final s in hits) _row(context, s),
                    if (hits.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(18),
                        child: Center(
                          child: Text('没有匹配的会话',
                              style: TextStyle(color: Tech.inkFaint, fontSize: 12.5)),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<AgentSessionSummary> _filter() {
    final all = widget.controller.sessions.toList()
      ..sort((a, b) => b.lastActiveAt.compareTo(a.lastActiveAt));
    if (_q.trim().isEmpty) return all;
    final lq = _q.trim().toLowerCase();
    return all.where((s) =>
        s.title.toLowerCase().contains(lq) ||
        (s.subtitle ?? '').toLowerCase().contains(lq)).toList();
  }

  Widget _row(BuildContext context, AgentSessionSummary s) {
    final skin = switch (s.platform) {
      AgentPlatform.dsh => PlatformSkin.dsh,
      AgentPlatform.zcode => PlatformSkin.zcode,
      AgentPlatform.antigravity => PlatformSkin.ag,
    };
    return ListTile(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: skin.primary.withValues(alpha: 0.16),
          border: Border.all(color: skin.primary.withValues(alpha: 0.5), width: 0.8),
        ),
        child: Text(skin.title.isEmpty ? '?' : skin.title[0],
            style: TextStyle(color: skin.accent, fontSize: 12, fontWeight: FontWeight.w800)),
      ),
      title: Text(s.title.isEmpty ? '未命名' : s.title,
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Tech.ink, fontSize: 13.5)),
      subtitle: Text(
        '${skin.title} · ${_stateLabel(s.status)} · ${_ago(s.lastActiveAt)}',
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Tech.inkFaint, fontSize: 11),
      ),
      trailing: s.running
          ? Container(width: 8, height: 8,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Tech.ok))
          : null,
      onTap: () => Navigator.pop(context, s),
    );
  }

  String _stateLabel(SessionStatus st) => switch (st) {
        SessionStatus.running => '运行中',
        SessionStatus.waitingApproval => '待审批',
        SessionStatus.completed => '完成',
        SessionStatus.error => '出错',
        SessionStatus.cancelled => '已打断',
        _ => '空闲',
      };

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
  }
}
