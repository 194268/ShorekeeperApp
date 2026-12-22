import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../adapters/antigravity_adapter.dart';
import '../../design/effects.dart';
import '../../design/flow_border.dart';
import '../../design/tech_background.dart';
import '../../design/tech_theme.dart';
import '../../state/app_controller.dart';
import '../mascot_media.dart';
import '../mascots.dart';
import '../portal_button.dart';

/// Antigravity 平台 Shell —— 「哈基米」Gemini 娘的星海工坊。
///
/// 视觉：官方欢迎页同款星空渐变（#060816 → #12245A）+ 紫蓝主色 + 粉内耳点缀；
/// 四角星光斑背景与失重漂浮的吉祥物。
/// 功能边界（docs/phase0/05/11）：Custom Tabs 配对/授权/工作台 + 探针状态机
/// 三态分离；远端会话事件流受信令协议抓包阻塞 —— 界面保留接入点并明确标注。
class AgShell extends StatefulWidget {
  const AgShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<AgShell> createState() => _AgShellState();
}

class _AgShellState extends State<AgShell> {
  AntigravityAdapter get ag => widget.controller.antigravity;
  final _url = TextEditingController();
  bool _probing = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
  }

  Future<void> _pair() async {
    final t = _url.text.trim();
    if (t.isEmpty) return _toast('先填 instance URL');
    final uri = Uri.tryParse(t);
    if (uri == null) return _toast('URL 无法解析');
    final r = await widget.controller.loginAntigravity(uri);
    _toast(r.ok ? '实例已配对（凭据加密保存）' : '配对失败：${r.error ?? '?'}');
    if (r.ok) {
      await _probe();
    }
  }

  Future<void> _probe() async {
    setState(() => _probing = true);
    final o = await ag.probeInstance(); // 内部 8s 超时
    if (mounted) setState(() => _probing = false);
    _toast('探针：${o.detail}');
  }

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return TechBackground(
      skin: skin,
      intensity: 0.62,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xB30A0E24), Color(0x770A0E24)],
              ),
              border: Border(bottom: BorderSide(color: Color(0x337C6BFF), width: 0.7)),
            ),
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 52,
                child: Row(
                  children: [
                    const SizedBox(width: 14),
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: skin.primary.withValues(alpha: 0.1),
                        border: Border.all(color: skin.primary.withValues(alpha: 0.55), width: 1),
                      ),
                      child: MascotMedia(mascot: Mascot.hachimi, size: 34, headOnly: true),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Antigravity', style: glowText(skin.glow, size: 16.5, weight: FontWeight.w800)),
                          ValueListenableBuilder(
                            valueListenable: ag.status,
                            builder: (context, s, _) => Text(
                              '哈基米 · ${_stateLabel(ag.pageState)}',
                              style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PortalButton(color: skin.accent),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            ),
          ),
        ),
        body: TechFlowClock(
          child: AnimatedBuilder(
          animation: ag,
          builder: (context, _) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 吉祥物 + 状态
                Center(
                  child: SizedBox.square(
                    dimension: 136,
                    child: MascotMedia(mascot: Mascot.hachimi, size: 136, circle: false),
                  ),
                ),
                const SizedBox(height: 6),
                Center(child: Text('哈基米 · 星海工坊', style: glowText(skin.glow, size: 18))),
                const SizedBox(height: 4),
                Center(
                  child: Text(
                    'Gemini 的反重力工坊 —— 手机是舷窗，代码仍在云端',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Tech.inkDim, fontSize: 12),
                  ),
                ),
                const SizedBox(height: 18),
                // 状态卡
                _StateCard(state: ag.pageState, detail: ag.status.value.detail, skin: skin),
                const SizedBox(height: 16),
                // 配对
                if (!ag.hasInstance) ...[
                  TextField(
                    controller: _url,
                    keyboardType: TextInputType.url,
                    style: const TextStyle(color: Tech.ink, fontSize: 13),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.rocket_launch_outlined, size: 19),
                      hintText: '粘贴 instance URL（antigravity.google.com/…）',
                    ),
                  ),
                  const SizedBox(height: 10),
                  GlowButton(
                    label: '配对实例',
                    icon: Icons.link_rounded,
                    color: skin.primary,
                    expand: true,
                    onPressed: _pair,
                  ),
                ] else ...[
                  GlowButton(
                    label: '打开工作台（Custom Tabs）',
                    icon: Icons.open_in_new_rounded,
                    color: skin.primary,
                    expand: true,
                    onPressed: () async {
                      final r = await ag.openWorkbench();
                      _toast(r.ok ? '已拉起外部浏览器' : (r.error ?? '打开失败'));
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: GlowButton(
                          label: _probing ? '探测中…' : '重新探测',
                          icon: Icons.radar_rounded,
                          color: skin.accent,
                          outlined: true,
                          busy: _probing,
                          onPressed: _probe,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GlowButton(
                          label: '重新授权',
                          icon: Icons.key_rounded,
                          color: Tech.warn,
                          outlined: true,
                          onPressed: () async {
                            // Google 登录必须走外部 Custom Tabs（嵌入式 WebView 被 Google 拦）
                            final r = await ag.openWorkbench();
                            _toast(r.ok ? '已拉起浏览器 —— 登录后回到 App 重新探测' : (r.error ?? '打开失败'));
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: () async {
                      await ag.logout(wipeCredentials: true);
                      _url.clear();
                      _toast('已清除实例凭据');
                    },
                    icon: const Icon(Icons.delete_forever_outlined, size: 15),
                    label: const Text('忘记此实例', style: TextStyle(fontSize: 12)),
                  ),
                ],
                const SizedBox(height: 22),
                // 复测 #11：App 内替代方案 —— 快捷操作台（不需要逐页跳浏览器）
                _QuickOps(skin: skin, ag: ag, onToast: _toast),
                const SizedBox(height: 14),
                // 为何必须外部 + App 内替代边界（复测 #11 的「明确说明」）
                GlassPanel(
                  tint: skin.primary,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.info_outline_rounded, size: 15, color: skin.accent),
                          const SizedBox(width: 8),
                          const Text('为什么登录/工作台必须走外部浏览器',
                              style: TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '① Google 禁止嵌入式 WebView 走 OAuth（disallowed_useragent 实测拦截），'
                        'App 内网页登录这条路被 Google 从协议层封死；\n'
                        '② 登录态在 Chrome 的加密 cookie 库里，App 无法导出复用，'
                        '所以「先在外部登录、再 App 内操作」也拿不到会话；\n'
                        '③ antigravity.google.com 的远端会话信令（WebRTC datachannel）'
                        '在本网络不可达（connect 000 实测），抓包需要可访问 Google 的网络。\n'
                        '以上任一解除前，App 内提供上面的快捷操作台作为替代：状态探测、'
                        'URL 管理、一键直达各页面 —— 协议补齐后事件流接入口直接点亮。',
                        style: TextStyle(color: Tech.inkDim, fontSize: 11.5, height: 1.6),
                      ),
                    ],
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

  String _stateLabel(AgPageState s) => switch (s) {
        AgPageState.unpaired => '未配对',
        AgPageState.unreachable => '网络不可达',
        AgPageState.needsAuth => '待授权',
        AgPageState.ready => '工作台就绪',
      };
}

class _StateCard extends StatelessWidget {
  const _StateCard({required this.state, required this.detail, required this.skin});

  final AgPageState state;
  final String? detail;
  final PlatformSkin skin;

  @override
  Widget build(BuildContext context) {
    final (color, icon, label) = switch (state) {
      AgPageState.ready => (Tech.ok, Icons.verified_rounded, '工作台就绪（Chrome 已登录）'),
      AgPageState.needsAuth => (Tech.warn, Icons.key_rounded, '需要授权 / 重新登录'),
      AgPageState.unreachable => (Tech.bad, Icons.wifi_off_rounded, '网络不可达（本网络可能无法访问 Google）'),
      AgPageState.unpaired => (Tech.inkFaint, Icons.rocket_launch_outlined, '未配对实例'),
    };
    return TechFlowBorder(
      color: color,
      radius: 18,
      intensity: 0.7,
      child: GlassPanel(
      tint: color,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
                if (detail != null && detail!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(detail!, style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
                  ),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}

/// App 内快捷操作台（复测 #11）：探测 / 打开工作台 / 复制与编辑实例 URL，
/// 一次点按直达，减少「为一个小动作跳出去一整个浏览器页」。
class _QuickOps extends StatelessWidget {
  const _QuickOps({required this.skin, required this.ag, required this.onToast});

  final PlatformSkin skin;
  final AntigravityAdapter ag;
  final void Function(String) onToast;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      tint: skin.accent,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.handyman_rounded, size: 15, color: skin.accent),
              const SizedBox(width: 8),
              const Text('App 内操作台',
                  style: TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GlowButton(
                label: '探测状态',
                icon: Icons.radar_rounded,
                color: skin.accent,
                outlined: true,
                onPressed: () async {
                  final o = await ag.probeInstance();
                  onToast('探针：${o.detail}');
                },
              ),
              GlowButton(
                label: '打开工作台',
                icon: Icons.open_in_new_rounded,
                color: skin.primary,
                outlined: true,
                onPressed: () async {
                  final r = await ag.openWorkbench();
                  onToast(r.ok ? '已拉起外部浏览器' : (r.error ?? '打开失败'));
                },
              ),
              GlowButton(
                label: '复制实例 URL',
                icon: Icons.copy_rounded,
                color: skin.accent,
                outlined: true,
                onPressed: () async {
                  final url = ag.instanceUrl;
                  if (url == null || url.isEmpty) {
                    onToast('尚无实例 URL');
                    return;
                  }
                  await Clipboard.setData(ClipboardData(text: url));
                  onToast('已复制');
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
