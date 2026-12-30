import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../adapters/antigravity_adapter.dart';
import '../../ag/agy_connector_client.dart';
import '../../design/effects.dart';
import '../../design/flow_border.dart';
import '../../design/tech_background.dart';
import '../../design/tech_theme.dart';
import '../../state/app_controller.dart';
import '../mascot_media.dart';
import '../mascots.dart';
import '../portal_button.dart';
import '../toast.dart';
import '../voice_input.dart';

/// Antigravity 平台 Shell —— 「哈基米」Gemini 娘的星海工坊。
///
/// 视觉：官方欢迎页同款星空渐变（#060816 → #12245A）+ 紫蓝主色 + 粉内耳点缀；
/// 四角星光斑背景与失重漂浮的吉祥物。
/// 功能边界（docs/phase0/05/11/14）：Custom Tabs 配对/授权/工作台 + 探针状态机；
/// **App 内操作**经「连接器」通道（复测 #11）——PC 侧薄连接器封装 `agy acp`，
/// App 直连 WebSocket（Tailscale/LAN）；协议与边界见 14 文档。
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

  // 复测 #11：连接器（App 内操作）
  final AgyConnectorClient _connector = AgyConnectorClient();
  final _connUrl = TextEditingController();
  final _connToken = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    _connUrl.dispose();
    _connToken.dispose();
    _connector.dispose();
    super.dispose();
  }

  /// 复测 #14 项 1：统一轻提示（顶部小胶囊、带「AG：」标注；替换 SnackBar）。
  void _toast(String msg) {
    if (!mounted) return;
    SkToast.show(context, platform: 'AG', message: msg);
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
      // 复测 #3：星空细节层（星云/星点/流光/流星）此前 0.62 太淡，真机上
      // 看起来「像没做」——细节层本身已挂载（_PlatformDetailPainter 走
      // PlatformId.ag 分支），是强度问题。提到 0.9。
      intensity: 0.9,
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
          builder: (context, _) => TechScrollFeedback(
            color: skin.accent,
            child: SingleChildScrollView(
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
                // 复测 #11：连接器（App 内操作）——
                _ConnectorCard(connector: _connector, onToast: _toast),
                const SizedBox(height: 14),
                // 复测 #14 项 4：agy acp / agy-remote / agy-acp 使用说明
                const _AgyGuideCard(),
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

/// 复测 #11：Antigravity 连接器卡 —— App 内操作的落地通道。
///
/// PC 侧连接器（外部组件，唯一硬边界）封装 `agy acp`（官方 ACP/stdio），
/// App 经 WebSocket+token 直连（Tailscale/LAN）。协议：docs/phase0/14 §6。
class _ConnectorCard extends StatelessWidget {
  const _ConnectorCard({required this.connector, required this.onToast});

  final AgyConnectorClient connector;
  final void Function(String) onToast;

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return AnimatedBuilder(
      animation: connector,
      builder: (context, _) {
        final connected = connector.connected;
        return GlassPanel(
          tint: skin.primary,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.usb_rounded,
                      size: 17, color: connected ? Tech.ok : skin.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '连接器 · App 内操作（实验）',
                      style: const TextStyle(
                          color: Tech.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (connector.state == ConnectorState.connecting)
                    const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.6)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'PC 侧跑一个薄连接器（封装 agy acp），App 直连。协议与自托管'
                '边界见 docs/phase0/14。',
                style: const TextStyle(color: Tech.inkDim, fontSize: 11),
              ),
              if (connector.error != null) ...[
                const SizedBox(height: 6),
                Text(connector.error!,
                    style: const TextStyle(
                        color: Tech.bad, fontSize: 11.5)),
              ],
              if (!connected) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _connUrlOf(context),
                  keyboardType: TextInputType.url,
                  style: const TextStyle(color: Tech.ink, fontSize: 12.5),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.lan_outlined, size: 17),
                    hintText: 'ws://<tailscale-ip>:9471/agy',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _connTokenOf(context),
                  obscureText: true,
                  style: const TextStyle(color: Tech.ink, fontSize: 12.5),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.key_rounded, size: 17),
                    hintText: '连接器启动时生成的 token',
                  ),
                ),
                const SizedBox(height: 8),
                // 复测 #15 项 6：可选 AES-256-GCM（连接器 --secret 对应）
                TextField(
                  controller: _connSecretOf(context),
                  obscureText: true,
                  style: const TextStyle(color: Tech.ink, fontSize: 12.5),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.enhanced_encryption_outlined, size: 17),
                    hintText: '加密 secret（可选——连接器 --secret 启用时必填）',
                  ),
                ),
                const SizedBox(height: 10),
                GlowButton(
                  label: '连接连接器',
                  icon: Icons.cable_rounded,
                  color: skin.primary,
                  expand: true,
                  onPressed: () {
                    final url = _connUrlOf(context).text;
                    final token = _connTokenOf(context).text;
                    final secret = _connSecretOf(context).text;
                    connector.connect(url, token, secret: secret);
                  },
                ),
              ] else ...[
                const SizedBox(height: 10),
                for (final a in connector.approvals)
                  _AgyApprovalTile(
                      approval: a,
                      accent: skin.accent,
                      onAnswer: (optionId) {
                        connector.answerApproval(a.id, optionId);
                        onToast('已应答：$optionId');
                      }),
                const SizedBox(height: 6),
                for (final s in connector.sessions)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.terminal_rounded,
                        size: 16, color: Tech.inkDim),
                    title: Text(s.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Tech.ink, fontSize: 13)),
                    onTap: () => connector.openSession(s.id),
                  ),
                if (connector.sessions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('暂无会话（连接器尚未回 list）',
                        style: TextStyle(color: Tech.inkFaint, fontSize: 11.5)),
                  ),
                for (final e in connector.liveTexts.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(e.value,
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Tech.inkDim, fontSize: 12, height: 1.5)),
                  ),
                const SizedBox(height: 6),
                // 复测 #15 项 5/6：连接器会话的发言行（此前客户端有
                // sendPrompt 但 UI 没有入口——AG 平台的「语音/发送」落点）。
                _AgyPromptRow(connector: connector, onToast: onToast),
                const SizedBox(height: 6),
                GlowButton(
                  label: '断开',
                  icon: Icons.link_off_rounded,
                  color: Tech.bad,
                  outlined: true,
                  expand: true,
                  onPressed: connector.disconnect,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  // StatelessWidget 里持有 controller —— 上下文级缓存（一页一份）
  static final Map<BuildContext, TextEditingController> _urlCaches = {};
  static final Map<BuildContext, TextEditingController> _tokenCaches = {};
  static final Map<BuildContext, TextEditingController> _secretCaches = {};

  TextEditingController _connUrlOf(BuildContext context) =>
      _urlCaches.putIfAbsent(context, TextEditingController.new);
  TextEditingController _connTokenOf(BuildContext context) =>
      _tokenCaches.putIfAbsent(context, TextEditingController.new);
  TextEditingController _connSecretOf(BuildContext context) =>
      _secretCaches.putIfAbsent(context, TextEditingController.new);
}

/// 复测 #15 项 5/6：连接器会话的发言行（prompt + 语音 + 发送）。
/// 目标会话 = connector.activeSessionId ?? 会话列表第一个；无会话时提示。
class _AgyPromptRow extends StatefulWidget {
  const _AgyPromptRow({required this.connector, required this.onToast});

  final AgyConnectorClient connector;
  final void Function(String) onToast;

  @override
  State<_AgyPromptRow> createState() => _AgyPromptRowState();
}

class _AgyPromptRowState extends State<_AgyPromptRow> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _voice() async {
    await SkVoice.toggle(_input, onError: widget.onToast);
    if (mounted) setState(() {});
  }

  void _send() {
    final t = _input.text.trim();
    if (t.isEmpty) return;
    final sid = widget.connector.activeSessionId ??
        (widget.connector.sessions.isEmpty ? null : widget.connector.sessions.first.id);
    if (sid == null) {
      widget.onToast('还没有会话——先连接器拉取列表并打开一个会话');
      return;
    }
    widget.connector.sendPrompt(sid, t);
    _input.clear();
    widget.connector.activeSessionId = sid;
    widget.onToast('已发送到连接器会话');
  }

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return Row(
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: skin.accent.withValues(alpha: 0.3), width: 0.8),
              color: Colors.white.withValues(alpha: 0.04),
            ),
            child: TextField(
              controller: _input,
              minLines: 1,
              maxLines: 4,
              style: const TextStyle(color: Tech.ink, fontSize: 13),
              onSubmitted: (_) => _send(),
              decoration: const InputDecoration(
                hintText: '向连接器会话提问…',
                hintStyle: TextStyle(color: Tech.inkFaint, fontSize: 11.5),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        BouncyPress(
          scale: 0.88,
          onTap: _voice,
          child: Container(
            width: 38,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: SkVoice.isListening
                  ? skin.accent.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.05),
              border: Border.all(
                  color: SkVoice.isListening
                      ? skin.accent.withValues(alpha: 0.6)
                      : Colors.white.withValues(alpha: 0.14),
                  width: 0.7),
            ),
            child: Icon(
                SkVoice.isListening ? Icons.mic_rounded : Icons.mic_none_rounded,
                size: 17,
                color: SkVoice.isListening ? skin.accent : Tech.inkDim),
          ),
        ),
        const SizedBox(width: 8),
        BouncyPress(
          scale: 0.88,
          onTap: _send,
          child: Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: skin.accent.withValues(alpha: 0.85),
            ),
            child: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 19),
          ),
        ),
      ],
    );
  }
}

/// 复测 #14 项 4：Antigravity 使用说明卡（可展开）。
/// 内容与 docs/phase0/16 同源：agy acp / agy-remote / agy-acp 三者是什么、
/// 「在 App 内怎么用」的路线 A 步骤、可内化与必须 PC 侧的边界。
class _AgyGuideCard extends StatelessWidget {
  const _AgyGuideCard();

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return GlassPanel(
      tint: skin.accent,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.map_rounded, size: 15, color: skin.accent),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('如何使用 Antigravity（agy）',
                    style: TextStyle(
                        color: Tech.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'agy acp —— 官方 CLI 子命令：ACP v1 stdio 服务器（JSON-RPC over '
            'stdin/stdout，不是网络服务），给编辑器（Zed 等）以子进程拉起；\n'
            'agy-remote —— 自托管加密移动 PWA：把手机桥接到本机 agy 终端会话'
            '（PTY/tmux 镜像 + AES-256-GCM WebSocket + 审批推送 + Shift+Tab '
            '模式切换）；agy-acp —— 第三方 ACP v1 适配器（pipx install '
            'agy-acp），包一层已认证的 agy 给任意 ACP 客户端。',
            style: TextStyle(color: Tech.inkDim, fontSize: 11.5, height: 1.55),
          ),
          const SizedBox(height: 10),
          const Text('在守岸人 App 里用（路线 A）',
              style: TextStyle(
                  color: Tech.ink, fontSize: 12.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text(
            '① PC：安装 Antigravity CLI 并登录 —— '
            'curl -fsSL https://antigravity.google/cli/install.sh | bash，'
            '然后 agy login；\n'
            '② PC：启动守岸人连接器（仓库 tooling/agy_connector.js，零依赖'
            ' Node 单文件）：\n'
            '    node tooling/agy_connector.js --cwd D:\\你的项目\n'
            '    控制台会打印 token；加 --secret <口令> 可开 AES-256-GCM 加密；\n'
            '③ 手机（同一 Tailscale/LAN）：上方「连接器」卡填 '
            'ws://<PC 的 Tailscale IP>:9471/agy + token（+ secret）→ 连接 → '
            '会话列表 / 流式回复 / 审批卡 / 发言（含语音输入）直接在 App 内操作。',
            style: TextStyle(color: Tech.inkDim, fontSize: 11.5, height: 1.55),
          ),
          const SizedBox(height: 10),
          const Text(
            '边界：审批转发 / 会话状态 / 执行模式 / 加密传输这四项 App 都能'
            '内化（agy-remote 有成熟先例，连接器已全部实现）；但 agy 二进制'
            '只存在于 PC——必须先在 PC 侧跑连接器或 agy-remote'
            '（协议契约与启动说明详见 docs/phase0/16 与 tooling/ 脚本头注释）。',
            style: TextStyle(color: Tech.inkDim, fontSize: 11.5, height: 1.55),
          ),
        ],
      ),
    );
  }
}

class _AgyApprovalTile extends StatelessWidget {
  const _AgyApprovalTile({
    required this.approval,
    required this.accent,
    required this.onAnswer,
  });

  final AgyApproval approval;
  final Color accent;
  final void Function(String optionId) onAnswer;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Tech.warn.withValues(alpha: 0.1),
        border: Border.all(color: Tech.warn.withValues(alpha: 0.5), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(approval.title,
              style: const TextStyle(color: Tech.ink, fontSize: 12.5, fontWeight: FontWeight.w700)),
          if (approval.body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(approval.body,
                  style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final o in approval.options)
                GestureDetector(
                  onTap: () => onAnswer(o.id),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: accent.withValues(alpha: 0.14),
                      border: Border.all(color: accent.withValues(alpha: 0.55), width: 0.8),
                    ),
                    child: Text(o.label,
                        style: TextStyle(color: accent, fontSize: 12)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

