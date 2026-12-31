import 'dart:math' as math;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../design/effects.dart';
import '../design/tech_background.dart';
import 'mascot_media.dart';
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
  /// 无限循环轮播：从中点起滑（中点 % 3 == 0 → DSH 在正中起步）。
  final _pages = PageController(
      viewportFraction: 0.66, initialPage: 3 * _OrbCarousel._loops ~/ 2);
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _onPageChanged(int vi) {
    setState(() => _index = vi % PlatformSkin.all.length);
    // 复测 #4：换页触觉——滑动换平台时指尖有一下轻叩，配合风纹可感知
    HapticFeedback.selectionClick();
  }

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
        await pushPage(
            context_,
            AgShell(controller: widget.controller, initialSession: session?.sessionId),
            motion: PageMotion.drop);
    }
  }

  Future<void> _unifiedSearch() async {
    final hit = await showModalBottomSheet<AgentSessionSummary>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _UnifiedSearchSheet(controller: widget.controller),
    );
    if (hit == null || !mounted) return;
    if (hit.platform == AgentPlatform.vcp) {
      // VCP 无深链参数——进 Shell 后在话题列表点选（复测 #17 项 5）。
      await pushPage(context, VcpShell(controller: widget.controller), motion: PageMotion.rise);
      return;
    }
    final skin = switch (hit.platform) {
      AgentPlatform.dsh => PlatformSkin.dsh,
      AgentPlatform.zcode => PlatformSkin.zcode,
      AgentPlatform.antigravity => PlatformSkin.ag,
      AgentPlatform.vcp => PlatformSkin.vcp,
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
                    onTapSide: (i) {
                      final cur = _pages.hasClients ? (_pages.page ?? 0) : 0.0;
                      final n = PlatformSkin.all.length;
                      // 最近的那一页同平台（向左向右都永远可达）
                      var target = (cur.round() - cur.round() % n) + i;
                      if ((target - cur).abs() > n) target -= (target > cur ? n : -n);
                      _pages.animateToPage(target,
                          duration: const Duration(milliseconds: 420),
                          curve: Curves.easeOutCubic);
                    },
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
  /// 复测需求：环绕动效必须**永续运动**——不随首页水平滑动换页而停成固定形态。
  /// 独立 AnimationController（repeat 永不停）+ RepaintBoundary 隔离：
  /// PageView 拖拽引发的整页重建不影响这层的帧时钟。
  ///
  /// 复测根因（第三轮）：旧实现把 `t: _c.value` 在 build 时取定、只靠
  /// `repaint: _c` 触发重绘 —— 重绘的是**同一个 painter 实例**，t 永远是
  /// build 那一刻的旧值 → 每帧都画同一帧（静止快照）。星球粒子走
  /// AnimatedBuilder 每帧拿新 t 所以会动，VCP 走的这条路径不会。
  /// 修复：与星球同路径——AnimatedBuilder 驱动，每帧重建 painter 带新 t。
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 9))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const dim = 176.0;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        return SizedBox(
          width: dim,
          height: dim - 6,
          child: Stack(
        alignment: Alignment.center,
        children: [
          // 远端层：轨道背面粒子 + 光带（粒子绕行 sin<0 时画在这层 → 被头像遮挡）
          RepaintBoundary(
            child: SizedBox.square(
              dimension: dim,
              child: CustomPaint(
                painter: _OrbitRibbonPainter(t: t, farSide: true),
              ),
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
          // 近端层：轨道正面粒子（越过头像前方 → 真实「绕着转」）
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _OrbitRibbonPainter(t: t, farSide: false),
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
      },
    );
  }
}

/// 环绕光带 + 星屑粒子（[farSide]=true 画远端半轨道，false 画近端）。
class _OrbitRibbonPainter extends CustomPainter {
  _OrbitRibbonPainter({required this.t, required this.farSide, Listenable? repaint})
      : super(repaint: repaint);

  final double t;
  final bool farSide;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final tau = math.pi * 2;
    if (farSide) {
      // 底部柔光（只画一次）
      canvas.drawCircle(
          c,
          size.width * 0.46,
          Paint()
            ..shader = RadialGradient(colors: [
              Tech.cyan.withValues(alpha: 0.16),
              Tech.cyan.withValues(alpha: 0),
            ]).createShader(Rect.fromCircle(center: c, radius: size.width * 0.46)));
    }
    // 复测 #1：轨道速度取整数倍（周期 9s 时相位无缝回绕，粒子不再跳变）；
    // 整体速度对齐「永续环绕、任何时刻都能看出在转」的体感。
    const orbits = [
      (0.86, 0.36, 0.0, 1.0),
      (0.92, 0.30, 1.2, -1.0),
      (0.80, 0.44, -0.9, 2.0),
    ];
    if (!farSide) {
      // 近端层：光带下半段淡前缘（有立体穿插感而不压头像）
      for (var i = 0; i < orbits.length; i++) {
        final (w, h, tilt, speed) = orbits[i];
        canvas.save();
        canvas.translate(c.dx, c.dy);
        canvas.rotate(tilt + math.sin(t * tau + i) * 0.08);
        final rect = Rect.fromCenter(center: Offset.zero, width: size.width * w, height: size.width * h);
        canvas.clipRect(Rect.fromLTWH(rect.left, 0, rect.width, rect.height));
        canvas.drawOval(
            rect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..shader = SweepGradient(
                startAngle: 0,
                endAngle: tau,
                transform: GradientRotation(t * tau * speed + i * 2.1),
                colors: [
                  Tech.cyan.withValues(alpha: 0),
                  Tech.cyan.withValues(alpha: 0.35),
                  const Color(0xFF8B7CFF).withValues(alpha: 0.25),
                  Tech.cyan.withValues(alpha: 0),
                  Tech.cyan.withValues(alpha: 0),
                ],
                stops: const [0, 0.18, 0.36, 0.6, 1],
              ).createShader(rect));
        canvas.restore();
      }
    }
    for (var i = 0; i < orbits.length; i++) {
      final (w, h, tilt, speed) = orbits[i];
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(tilt + math.sin(t * tau + i) * 0.08);
      final rect = Rect.fromCenter(center: Offset.zero, width: size.width * w, height: size.width * h);
      if (farSide) {
        // 光带：扫掠渐变的描边环（整环只画在远端层）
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
        // 奔跑光点（远端时画在这层）
        final a = t * tau * speed + i * 2.1 + 0.18;
        if (math.sin(a) < 0) {
          canvas.drawCircle(
              Offset(math.cos(a) * rect.width / 2, math.sin(a) * rect.height / 2),
              2.6,
              Paint()..color = Colors.white.withValues(alpha: 0.75));
        }
      }
      // 星屑粒子：每条轨道 8 颗，前后由 sin(a) 决定归属层。
      // 复测 #2：体感对齐星球粒子（_PlanetPainter）——白/青/紫混色、
      // 近端大而亮 + 柔光晕、远端小而淡，深浅由 sin 深度决定。
      for (var p = 0; p < 8; p++) {
        final a = (t * tau * speed + p * tau / 8 + i * 1.7) % tau;
        final sinA = math.sin(a);
        final isFar = sinA < 0;
        if (isFar != farSide) continue;
        final x = math.cos(a) * rect.width / 2;
        final y = sinA * rect.height / 2;
        final depth = sinA.abs();
        final twinkle = 0.55 + 0.45 * math.sin(t * tau * 2 + p * 2.4 + i);
        final color = switch (p % 3) {
          0 => Colors.white,
          1 => Tech.cyan,
          _ => const Color(0xFF8B7CFF),
        };
        final radius = (isFar ? 1.0 : 1.6) + depth * 1.8;
        final alpha = ((isFar ? 0.30 : 0.62) + depth * 0.33) * twinkle;
        final pos = Offset(x, y);
        if (!isFar) {
          // 近端柔光晕（粒子可感知的关键）
          canvas.drawCircle(
              pos,
              radius * 2.6,
              Paint()
                ..shader = RadialGradient(colors: [
                  color.withValues(alpha: 0.30 * twinkle),
                  color.withValues(alpha: 0),
                ]).createShader(Rect.fromCircle(center: pos, radius: radius * 2.6)));
        }
        canvas.drawCircle(
            pos,
            radius,
            Paint()..color = color.withValues(alpha: alpha.clamp(0.0, 1.0)));
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_OrbitRibbonPainter old) => old.t != t || old.farSide != farSide;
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

  /// 复测修复「DSH 往左滑划不动 / 应能滑到 Antigravity」：
  /// 有限 3 页 PageView 在端点被吞手势且方向受限；改为**无限循环轮播**
  /// （大页数取模），任何平台向任何方向滑都永远有下一页——
  /// DSH 左滑依次到 ZCode → Antigravity → 回 DSH，永不到头。
  static const _loops = 501;

  @override
  Widget build(BuildContext context) {
    final n = PlatformSkin.all.length;
    return SwipeStreakScope(
      color: PlatformSkin.all[index.clamp(0, n - 1)].accent,
      axis: Axis.horizontal,
      child: PageView.builder(
      controller: controller,
      itemCount: n * _loops,
      physics: const BouncingScrollPhysics(
          decelerationRate: ScrollDecelerationRate.fast),
      onPageChanged: onPageChanged,
      itemBuilder: (context, vi) {
        final i = vi % n;
        return AnimatedBuilder(
          animation: controller,
          builder: (context, child) {
            double page;
            try {
              page = controller.page ?? (n * _loops ~/ 2).toDouble();
            } catch (_) {
              page = (n * _loops ~/ 2).toDouble();
            }
            final off = (page - vi).clamp(-1.4, 1.4);
            final f = off.clamp(-1.0, 1.0);
            final perspective = Matrix4.identity()
              ..setEntry(3, 2, 0.0014)
              ..translate(f * MediaQuery.sizeOf(context).width * 0.05)
              ..rotateY(-f * 0.85)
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
      ),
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

  /// 复测 #1：主页 Q 版吉祥物**统一尺寸旋钮**——三颗星球上的小人大小完全
  /// 一致（不随星球居中/侧位的缩放变化），且比星球小一圈（星球中位 208 /
  /// 侧位 176，小人固定 148）。要调主页小人大小，只改这一个数。
  static const homeMascotSize = 148.0;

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
                    // 远端层：星球本体（晨昏线/自转斑块/大气光）+ 星环远半 + 粒子远端
                    CustomPaint(
                      size: Size.square(d + 44),
                      painter: _PlanetPainter(
                        t: _c.value,
                        skin: skin,
                        diameter: d,
                        farSide: true,
                        repaint: _c,
                      ),
                    ),
                    // 星球交互层：表面流纹 + 高光 + 吉祥物动图
                    BouncyPress(
                      scale: 0.93,
                      onTap: widget.onTap,
                      child: ClipOval(
                        child: SizedBox(
                          width: d,
                          height: d,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: _SphereFlowPainter(t: _c.value, color: skin.accent),
                                ),
                              ),
                              Positioned(
                                top: d * 0.06,
                                left: d * 0.16,
                                child: Container(
                                  width: d * 0.36,
                                  height: d * 0.17,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(colors: [
                                      Colors.white.withValues(alpha: 0.55),
                                      Colors.white.withValues(alpha: 0),
                                    ]),
                                  ),
                                ),
                              ),
                              MascotMedia(
                                mascot: _mascot,
                                // 复测 #1：统一尺寸（不随星球 d 缩放），比星球小一圈
                                size: homeMascotSize,
                                circle: false,
                                // 复测 #9：吉祥物热区 → 跳转对应平台
                                onNavigate: widget.onTap,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // 近端层：星环近半弧 + 粒子近端（穿越星球前方）
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _PlanetPainter(
                            t: _c.value,
                            skin: skin,
                            diameter: d,
                            farSide: false,
                            repaint: _c,
                          ),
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
      PlatformId.ag => widget.app.antigravity.connector.savedUrl.isEmpty
          ? '未连接连接器'
          : (widget.app.antigravity.connector.connected ? '连接器在线' : '连接器待连'),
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

/// 立体星球 painter（复测需求：球体改为星球立体模型 + 粒子叠加关系）。
///
/// - [farSide]=true：星球本体（球面明暗 + 晨昏线 + 自转表面斑块 + 大气边缘光）
///   + 星环远半 + 轨道粒子远端 —— 画在交互层之下，被星球遮挡；
/// - [farSide]=false：星环近半弧 + 轨道粒子近端 —— 穿越星球前方。
/// 遮挡关系由此形成真实的 3D 穿插。
class _PlanetPainter extends CustomPainter {
  _PlanetPainter({
    required this.t,
    required this.skin,
    required this.diameter,
    required this.farSide,
    required Listenable? repaint,
  }) : super(repaint: repaint);

  final double t;
  final PlatformSkin skin;
  final double diameter;
  final bool farSide;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final tau = math.pi * 2;
    final orbR = diameter / 2;
    final ringRect = Rect.fromCenter(
        center: c, width: size.width * 0.94, height: size.width * 0.30);

    if (farSide) {
      // ── 星球本体（复测 #3：立体感重做——投影/四段径向/高光/晨昏线/边缘光）──
      // 投影：星球右下方的暗色柔影（球体悬浮感的来源）
      canvas.drawCircle(
          Offset(c.dx + orbR * 0.16, c.dy + orbR * 0.22),
          orbR * 1.0,
          Paint()
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10)
            ..color = Colors.black.withValues(alpha: 0.38));
      // 大气背光晕：星球外围一圈主色光雾（发光天体的「辉光」）
      canvas.drawCircle(
          c,
          orbR * 1.22,
          Paint()
            ..shader = RadialGradient(colors: [
              skin.glow.withValues(alpha: 0.14),
              skin.glow.withValues(alpha: 0.05),
              skin.glow.withValues(alpha: 0),
            ], stops: const [0.62, 0.8, 1]).createShader(
                  Rect.fromCircle(center: c, radius: orbR * 1.22),
                ));
      // 基底：四段径向渐变（核心亮 → 中间调 → 暗缘，光源自左上）
      canvas.drawCircle(
          c,
          orbR,
          Paint()
            ..shader = RadialGradient(
              center: const Alignment(-0.38, -0.42),
              radius: 1.35,
              colors: [
                Color.lerp(skin.primary, Colors.white, 0.62)!,
                Color.lerp(skin.primary, Colors.white, 0.18)!,
                skin.primary,
                Color.lerp(skin.primary, Colors.black, 0.66)!,
              ],
              stops: const [0, 0.28, 0.58, 1],
            ).createShader(Rect.fromCircle(center: c, radius: orbR)));
      // 自转表面斑块（沿纬度横移，裁剪在球内）
      canvas.save();
      canvas.clipPath(
          Path()..addOval(Rect.fromCircle(center: c, radius: orbR - 0.5)));
      for (var i = 0; i < 3; i++) {
        final u = ((t * (0.03 + i * 0.012)) + i * 0.37) % 1.4 - 0.2;
        final y = c.dy + orbR * (0.26 - i * 0.22);
        final rx = orbR * (0.34 - i * 0.06);
        final ry = rx * (0.30 + i * 0.08);
        final cx = c.dx + (u * 2 - 0.2) * size.width * 0.42;
        final shade = Color.lerp(skin.primary, Colors.black, 0.28 + i * 0.1)!;
        canvas.drawOval(
            Rect.fromCenter(center: Offset(cx, y), width: rx * 2, height: ry * 2),
            Paint()..color = shade.withValues(alpha: 0.20));
      }
      // 晨昏线阴影（右侧月牙暗面，柔化边缘 + 加深）
      canvas.drawCircle(
          Offset(c.dx + orbR * 0.52, c.dy - orbR * 0.1),
          orbR * 0.92,
          Paint()
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3)
            ..shader = RadialGradient(
              center: const Alignment(-0.6, 0),
              radius: 1.1,
              colors: [
                Colors.black.withValues(alpha: 0),
                Colors.black.withValues(alpha: 0.52),
              ],
              stops: const [0.5, 1],
            ).createShader(Rect.fromCircle(center: c, radius: orbR)));
      // 镜面高光：光源处的亮斑（玻璃珠质感的关键一层）
      canvas.drawCircle(
          Offset(c.dx - orbR * 0.38, c.dy - orbR * 0.42),
          orbR * 0.30,
          Paint()
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
            ..shader = RadialGradient(colors: [
              Colors.white.withValues(alpha: 0.55),
              Colors.white.withValues(alpha: 0),
            ]).createShader(Rect.fromCircle(
                center: Offset(c.dx - orbR * 0.38, c.dy - orbR * 0.42),
                radius: orbR * 0.30)));
      canvas.restore();
      // 大气边缘光（双层）：受光侧亮青弧 + 全周细描边
      final litAngle = -2.356; // 光源方向（左上 ≈ -135°）
      final rimRect = Rect.fromCircle(center: c, radius: orbR + 1.2);
      canvas.drawCircle(
          c,
          orbR + 1.2,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..shader = SweepGradient(
              startAngle: litAngle,
              endAngle: litAngle + math.pi * 2,
              transform: const GradientRotation(0),
              colors: [
                Colors.white.withValues(alpha: 0.65),
                skin.accent.withValues(alpha: 0.30),
                skin.accent.withValues(alpha: 0.05),
                skin.accent.withValues(alpha: 0.28),
                Colors.white.withValues(alpha: 0.65),
              ],
              stops: const [0, 0.22, 0.5, 0.78, 1],
            ).createShader(rimRect));
      canvas.drawCircle(
          c,
          orbR + 6.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6)
            ..color = skin.glow.withValues(alpha: 0.26));
      // 星环远半 + 环上卫星（远端引导点）
      _drawRing(canvas, ringRect, full: true);
    } else {
      _drawRing(canvas, ringRect, full: false);
    }

    // ── 轨道粒子（椭圆轨道，sin 决定前后层）──
    const orbits = [(0.94, 0.40, -0.38), (0.82, 0.50, 0.22)];
    for (var i = 0; i < orbits.length; i++) {
      final (w, h, tilt) = orbits[i];
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(tilt);
      final rect = Rect.fromCenter(
          center: Offset.zero, width: size.width * w, height: size.width * h);
      for (var p = 0; p < 7; p++) {
        final a = (t * tau * (0.5 + i * 0.35) + p * tau / 7 + i * 2.3) % tau;
        final sinA = math.sin(a);
        final isFar = sinA < 0;
        if (isFar != farSide) continue;
        final x = math.cos(a) * rect.width / 2;
        final y = sinA * rect.height / 2;
        final depth = sinA.abs();
        canvas.drawCircle(
            Offset(x, y),
            (isFar ? 1.0 : 1.5) + depth * 1.6,
            Paint()
              ..color = (p.isEven ? Colors.white : skin.accent)
                  .withValues(alpha: (isFar ? 0.25 : 0.55) + depth * 0.35));
      }
      canvas.restore();
    }
  }

  void _drawRing(Canvas canvas, Rect rect, {required bool full}) {
    final tau = math.pi * 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: tau,
        transform: GradientRotation(t * tau * 1.3),
        colors: [
          skin.glow.withValues(alpha: 0.05),
          skin.glow.withValues(alpha: 0.85),
          skin.glow.withValues(alpha: 0.05),
          skin.glow.withValues(alpha: 0.45),
          skin.glow.withValues(alpha: 0.05),
        ],
      ).createShader(rect);
    if (full) {
      canvas.drawOval(rect, paint);
      final a = t * tau * 1.3;
      final y = math.sin(a) * rect.height / 2;
      if (y < 0) {
        canvas.drawCircle(
            Offset(rect.center.dx + math.cos(a) * rect.width / 2,
                rect.center.dy + y),
            3.0,
            Paint()..color = Colors.white.withValues(alpha: 0.9));
      }
    } else {
      // 只画下半段（视觉上在星球前方）
      canvas.save();
      canvas.clipRect(
          Rect.fromLTWH(rect.left, rect.center.dy, rect.width, rect.height / 2));
      canvas.drawOval(rect, paint);
      final a = t * tau * 1.3;
      final y = math.sin(a) * rect.height / 2;
      if (y >= 0) {
        canvas.drawCircle(
            Offset(rect.center.dx + math.cos(a) * rect.width / 2,
                rect.center.dy + y),
            3.2,
            Paint()..color = Colors.white);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PlanetPainter old) =>
      old.t != t || old.farSide != farSide || old.skin != skin;
}

/// 球面流动纹理（横向数据流线随时间平移，裁剪在球内）。
class _SphereFlowPainter extends CustomPainter {
  _SphereFlowPainter({required this.t, required this.color});

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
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

  /// DSH 全文检索命中（复测 #17 项 5）：标题过滤覆盖不了「只记得说过什么」
  /// 的会话——引擎 `session/search` 全文命中并入结果（snippet 进 subtitle）。
  List<AgentSessionSummary> _fullTextHits = [];
  Timer? _ftDebounce;
  bool _ftLoading = false;

  @override
  void initState() {
    super.initState();
    widget.controller.refreshSessions();
  }

  @override
  void dispose() {
    _ftDebounce?.cancel();
    super.dispose();
  }

  void _onQuery(String v) {
    setState(() => _q = v);
    _ftDebounce?.cancel();
    if (v.trim().isEmpty) {
      _fullTextHits = [];
      return;
    }
    _ftDebounce = Timer(const Duration(milliseconds: 420), _fetchFullText);
  }

  Future<void> _fetchFullText() async {
    final q = _q.trim();
    if (q.isEmpty) return;
    if (mounted) setState(() => _ftLoading = true);
    try {
      final hits = await widget.controller.searchDshFullText(q);
      if (!mounted || _q.trim() != q) return;
      setState(() {
        _fullTextHits = hits;
        _ftLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _ftLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
            onChanged: _onQuery,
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
                final hits = _merged();
                return ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    for (final s in hits) _row(context, s),
                    if (hits.isEmpty && !_ftLoading)
                      const Padding(
                        padding: EdgeInsets.all(18),
                        child: Center(
                          child: Text('没有匹配的会话',
                              style: TextStyle(color: Tech.inkFaint, fontSize: 12.5)),
                        ),
                      ),
                    if (_ftLoading)
                      const Padding(
                        padding: EdgeInsets.all(10),
                        child: Center(
                          child:
                              SizedBox.square(
                            dimension: 15,
                            child: CircularProgressIndicator(strokeWidth: 1.6)),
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

  /// 跨平台合并（复测 #17 项 5）：四平台全部会话（DSH/ZCode 适配器 +
  /// AG 连接器 + VCP topics，AppController.refreshSessions 已聚合）本地
  /// 标题/副标题过滤 + DSH 全文命中并入（按 platform/sessionId 去重，
  /// 按最近活跃排序）。
  List<AgentSessionSummary> _merged() {
    final all = widget.controller.sessions.toList()
      ..sort((a, b) => b.lastActiveAt.compareTo(a.lastActiveAt));
    final q = _q.trim();
    if (q.isEmpty) return all;
    final lq = q.toLowerCase();
    final local = all
        .where((s) =>
            s.title.toLowerCase().contains(lq) ||
            (s.subtitle ?? '').toLowerCase().contains(lq))
        .toList();
    final seen = {for (final s in local) '${s.platform.name}/${s.sessionId}'};
    final merged = [
      ...local,
      for (final h in _fullTextHits)
        if (!seen.contains('${h.platform.name}/${h.sessionId}')) h,
    ]..sort((a, b) => b.lastActiveAt.compareTo(a.lastActiveAt));
    return merged;
  }

  Widget _row(BuildContext context, AgentSessionSummary s) {
    final skin = switch (s.platform) {
      AgentPlatform.dsh => PlatformSkin.dsh,
      AgentPlatform.zcode => PlatformSkin.zcode,
      AgentPlatform.antigravity => PlatformSkin.ag,
      AgentPlatform.vcp => PlatformSkin.vcp,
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
