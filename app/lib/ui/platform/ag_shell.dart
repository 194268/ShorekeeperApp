import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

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
///
/// 复测 #16 重写为与 DSH/ZCode 对齐的交互范式（此前是连接控制台平铺页，
/// 「连上了但看不到交互、看不到历史会话」）：
/// - **左侧边栏** = 会话列表（历史 + 活跃，按最近更新排序）+ 新会话 + 快捷操作；
/// - **对话流式区** = 会话转录气泡（user/text/thinking/step/system），
///   历史经 session/load 重放进转录，流式帧实时追加；
/// - **输入栏** = 输入 + 语音（SkVoice）+ 发送/打断（流式时变打断）；
/// - **审批** = 顶部横幅卡（选项点按应答，绝不代答）；
/// - 连接器 URL/token/secret 持久化（token 被拒 → needsAuth 态提示重输）。
class AgShell extends StatefulWidget {
  const AgShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<AgShell> createState() => _AgShellState();
}

class _AgShellState extends State<AgShell> {
  AntigravityAdapter get ag => widget.controller.antigravity;
  final AgyConnectorClient _connector = AgyConnectorClient();
  final _url = TextEditingController();
  final _connUrl = TextEditingController();
  final _connToken = TextEditingController();
  final _connSecret = TextEditingController();
  bool _probing = false;

  static const _vaultNs = 'agy.connector';

  @override
  void initState() {
    super.initState();
    final vault = widget.controller.vault;
    _connector.secretReader = (k) => vault.readSecret(_vaultNs, k);
    _connector.secretWriter = (k, v) => vault.writeSecret(_vaultNs, k, v);
    _connector.secretDeleter = (k) => vault.deleteSecret(_vaultNs, k);
    _connector.addListener(_onConnectorChanged);
    _restore();
  }

  @override
  void dispose() {
    _connector.removeListener(_onConnectorChanged);
    _url.dispose();
    _connUrl.dispose();
    _connToken.dispose();
    _connSecret.dispose();
    _connector.dispose();
    super.dispose();
  }

  /// 复测 #16：连接器状态联动——token 被拒（needsAuth）时清空 token 框，
  /// 提示重新输入；已存配置读回预填；有存档则自动重连（PC 重启后 auth_denied
  /// 会把 token 擦掉并回到此态，绝不静默失败）。
  Future<void> _restore() async {
    await _connector.loadSaved();
    if (!mounted) return;
    setState(() {
      _connUrl.text = _connector.savedUrl;
      _connToken.text = _connector.savedToken;
      _connSecret.text = _connector.savedSecret;
    });
    if (_connector.savedUrl.isNotEmpty && _connector.savedToken.isNotEmpty) {
      await _connector.connect(_connector.savedUrl, _connector.savedToken,
          secret: _connector.savedSecret);
    }
  }

  void _onConnectorChanged() {
    if (_connector.state == ConnectorState.needsAuth &&
        _connToken.text.isNotEmpty) {
      _connToken.clear();
    }
  }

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

  void _connect() {
    final url = _connUrl.text.trim();
    final token = _connToken.text.trim();
    if (url.isEmpty) return _toast('先填连接器 URL');
    if (token.isEmpty) return _toast('先填 token（PC 端连接器控制台打印）');
    _connector.connect(url, token, secret: _connSecret.text);
  }

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return TechBackground(
      skin: skin,
      // 复测 #3：星空细节层强度（0.62 太淡，真机上「像没做」）——0.9。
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
                    const SizedBox(width: 6),
                    Builder(
                      builder: (context) => IconButton(
                        tooltip: '会话列表',
                        icon: const Icon(Icons.menu_rounded, color: Tech.ink, size: 21),
                        onPressed: () => Scaffold.of(context).openDrawer(),
                      ),
                    ),
                    const SizedBox(width: 4),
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
                            builder: (context, s, _) => AnimatedBuilder(
                              animation: _connector,
                              builder: (context, _) => Text(
                                '哈基米 · ${_connector.connected ? '连接器在线' : _stateLabel(ag.pageState)}',
                                style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                              ),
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
        drawer: _AgySidebar(connector: _connector, ag: ag, onToast: _toast),
        body: TechFlowClock(
          child: AnimatedBuilder(
            animation: Listenable.merge([ag, _connector]),
            builder: (context, _) => _connector.connected
                ? _ConversationPane(
                    connector: _connector,
                    skin: skin,
                    onToast: _toast,
                  )
                : _ConnectHome(
                    shell: this,
                    skin: skin,
                    connector: _connector,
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

// ═══════════════════════════ 连接前主页（原控制台范式收编） ═══════════════════════════

class _ConnectHome extends StatelessWidget {
  const _ConnectHome({required this.shell, required this.skin, required this.connector});

  final _AgShellState shell;
  final PlatformSkin skin;
  final AgyConnectorClient connector;

  @override
  Widget build(BuildContext context) {
    final ag = shell.ag;
    return TechScrollFeedback(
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
            const Center(
              child: Text(
                'Gemini 的反重力工坊 —— 手机是舷窗，代码仍在云端',
                textAlign: TextAlign.center,
                style: TextStyle(color: Tech.inkDim, fontSize: 12),
              ),
            ),
            const SizedBox(height: 18),
            _StateCard(state: ag.pageState, detail: ag.status.value.detail, skin: skin),
            const SizedBox(height: 16),
            // 连接器（App 内操作）——重连/首连都在这里
            _ConnectorForm(shell: shell, connector: connector),
            const SizedBox(height: 16),
            // 配对（Custom Tabs 路线）
            if (!ag.hasInstance) ...[
              TextField(
                controller: shell._url,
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
                onPressed: shell._pair,
              ),
            ] else ...[
              GlowButton(
                label: '打开工作台（Custom Tabs）',
                icon: Icons.open_in_new_rounded,
                color: skin.primary,
                expand: true,
                onPressed: () async {
                  final r = await ag.openWorkbench();
                  shell._toast(r.ok ? '已拉起外部浏览器' : (r.error ?? '打开失败'));
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: GlowButton(
                      label: shell._probing ? '探测中…' : '重新探测',
                      icon: Icons.radar_rounded,
                      color: skin.accent,
                      outlined: true,
                      busy: shell._probing,
                      onPressed: shell._probe,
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
                        shell._toast(r.ok ? '已拉起浏览器 —— 登录后回到 App 重新探测' : (r.error ?? '打开失败'));
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () async {
                  await ag.logout(wipeCredentials: true);
                  shell._url.clear();
                  shell._toast('已清除实例凭据');
                },
                icon: const Icon(Icons.delete_forever_outlined, size: 15),
                label: const Text('忘记此实例', style: TextStyle(fontSize: 12)),
              ),
            ],
            const SizedBox(height: 22),
            _QuickOps(skin: skin, ag: ag, onToast: shell._toast),
            const SizedBox(height: 14),
            const _AgyGuideCard(),
            const SizedBox(height: 14),
            // 为何必须外部 + App 内替代边界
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
    );
  }
}

/// 复测 #16：连接器连接表单——URL/token/secret 持久化（loadSaved 预填），
/// token 被拒 → needsAuth 态琥珀卡提示重新输入（PC 重启后旧 token 失效）。
class _ConnectorForm extends StatelessWidget {
  const _ConnectorForm({required this.shell, required this.connector});

  final _AgShellState shell;
  final AgyConnectorClient connector;

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return GlassPanel(
      tint: skin.primary,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.usb_rounded, size: 17, color: skin.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('连接器 · App 内操作',
                    style: TextStyle(
                        color: Tech.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700)),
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
            'PC 侧：node tooling/agy_connector.js --cwd D:\\你的项目（打印 token）。'
            '连接成功即记住 URL/token；PC 重启后旧 token 失效，会被要求重新输入。',
            style: const TextStyle(color: Tech.inkDim, fontSize: 11, height: 1.5),
          ),
          // token 失效态（复测 #16）——不再是静默失败
          if (connector.state == ConnectorState.needsAuth) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: Tech.warn.withValues(alpha: 0.1),
                border: Border.all(color: Tech.warn.withValues(alpha: 0.5), width: 0.8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.key_off_rounded, size: 16, color: Tech.warn),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      connector.error ?? 'token 已失效——请重新输入',
                      style: const TextStyle(color: Tech.warn, fontSize: 11.5, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (connector.error != null) ...[
            const SizedBox(height: 6),
            Text(connector.error!, style: const TextStyle(color: Tech.bad, fontSize: 11.5)),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: shell._connUrl,
            keyboardType: TextInputType.url,
            style: const TextStyle(color: Tech.ink, fontSize: 12.5),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.lan_outlined, size: 17),
              hintText: 'ws://<tailscale-ip>:9471/agy',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: shell._connToken,
            obscureText: true,
            style: const TextStyle(color: Tech.ink, fontSize: 12.5),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.key_rounded, size: 17),
              hintText: connector.state == ConnectorState.needsAuth
                  ? '重新输入新 token（PC 控制台重新打印）'
                  : '连接器启动时生成的 token',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: shell._connSecret,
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
            onPressed: shell._connect,
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════ 连接后：对话范式 ═══════════════════════════

class _ConversationPane extends StatelessWidget {
  const _ConversationPane({required this.connector, required this.skin, required this.onToast});

  final AgyConnectorClient connector;
  final PlatformSkin skin;
  final void Function(String) onToast;

  @override
  Widget build(BuildContext context) {
    final sid = connector.activeSessionId;
    return Column(
      children: [
        // 审批横幅（复测 #16：与其他平台同范式——审批卡置顶、点按应答）
        for (final a in connector.approvals)
          _AgyApprovalTile(
            approval: a,
            accent: skin.accent,
            onAnswer: (optionId) {
              connector.answerApproval(a.id, optionId);
              onToast('已应答：$optionId');
            },
          ),
        if (connector.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: Text(connector.error!,
                style: const TextStyle(color: Tech.bad, fontSize: 11.5)),
          ),
        Expanded(
          child: sid == null
              ? const _EmptySessionState()
              : _AgyTranscript(connector: connector, sessionId: sid, skin: skin),
        ),
        // 输入栏（对齐 DSH/ZCode：输入 + 语音 + 发送/打断）
        _AgyComposer(connector: connector, skin: skin, onToast: onToast),
        const SizedBox(height: 6),
      ],
    );
  }
}

class _EmptySessionState extends StatelessWidget {
  const _EmptySessionState();

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox.square(
            dimension: 110,
            child: MascotMedia(mascot: Mascot.hachimi, size: 110, circle: false),
          ),
          const SizedBox(height: 10),
          const Text('从左侧选择一个会话，或点「新会话」开始',
              style: TextStyle(color: Tech.inkDim, fontSize: 13)),
          const SizedBox(height: 4),
          const Text('历史会话的完整内容会在打开时重放',
              style: TextStyle(color: Tech.inkFaint, fontSize: 11)),
          const SizedBox(height: 2),
          Text('（PC 侧连接器需保持运行）',
              style: TextStyle(color: skin.accent.withValues(alpha: 0.6), fontSize: 11)),
        ],
      ),
    );
  }
}

/// 会话转录流（复测 #16）：turn 帧气泡。reverse ListView 天然贴底。
class _AgyTranscript extends StatelessWidget {
  const _AgyTranscript({required this.connector, required this.sessionId, required this.skin});

  final AgyConnectorClient connector;
  final String sessionId;
  final PlatformSkin skin;

  @override
  Widget build(BuildContext context) {
    final turns = connector.transcriptOf(sessionId).reversed.toList();
    final loading = connector.isHistoryLoading(sessionId);
    return TechScrollFeedback(
      color: skin.accent,
      child: ListView.builder(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        itemCount: turns.length + (loading ? 1 : 0),
        itemBuilder: (context, i) {
          if (loading && i == 0) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Center(child: _HistoryLoadingChip()),
            );
          }
          final idx = loading ? i - 1 : i;
          return _AgyTurnBubble(turn: turns[idx], skin: skin);
        },
      ),
    );
  }
}

/// 「历史重放中」收束前的小指示（history_end 到达后消失）。
class _HistoryLoadingChip extends StatefulWidget {
  const _HistoryLoadingChip();

  @override
  State<_HistoryLoadingChip> createState() => _HistoryLoadingChipState();
}

class _HistoryLoadingChipState extends State<_HistoryLoadingChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
        ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 0.35, end: 1.0).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 11,
            child: CircularProgressIndicator(strokeWidth: 1.4, color: PlatformSkin.ag.accent),
          ),
          const SizedBox(width: 7),
          const Text('正在重放历史…', style: TextStyle(color: Tech.inkDim, fontSize: 11.5)),
        ],
      ),
    );
  }
}

/// turn 气泡：user 右侧 / text 左侧 Markdown / thinking 暗色 / step 步骤条 /
/// system 居中说明。
class _AgyTurnBubble extends StatelessWidget {
  const _AgyTurnBubble({required this.turn, required this.skin});

  final AgyTurn turn;
  final PlatformSkin skin;

  @override
  Widget build(BuildContext context) {
    switch (turn.kind) {
      case 'user':
        return Align(
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.only(left: 44, top: 4, bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
            decoration: BoxDecoration(
              color: skin.accent.withValues(alpha: 0.16),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(15), topRight: Radius.circular(15),
                bottomLeft: Radius.circular(15), bottomRight: Radius.circular(3),
              ),
              border: Border.all(color: skin.accent.withValues(alpha: 0.45), width: 0.8),
            ),
            child: SelectableText(turn.text,
                style: const TextStyle(color: Tech.ink, fontSize: 14, height: 1.45)),
          ),
        );
      case 'thinking':
        return Align(
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(right: 44, top: 3, bottom: 3),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              color: Colors.white.withValues(alpha: 0.03),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 0.7),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.psychology_alt_rounded, size: 13, color: Tech.inkDim),
                  const SizedBox(width: 5),
                  Text('思考', style: TextStyle(color: Tech.inkDim, fontSize: 11)),
                ]),
                const SizedBox(height: 4),
                SelectableText(turn.text,
                    style: TextStyle(
                        color: Tech.inkDim.withValues(alpha: 0.85),
                        fontSize: 12.5, height: 1.5, fontStyle: FontStyle.italic)),
              ],
            ),
          ),
        );
      case 'step':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              const SizedBox(width: 14),
              Icon(Icons.build_circle_outlined, size: 13, color: skin.accent.withValues(alpha: 0.8)),
              const SizedBox(width: 7),
              Flexible(
                child: Text(turn.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: skin.accent.withValues(alpha: 0.9), fontSize: 11.5)),
              ),
            ],
          ),
        );
      case 'system':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Center(
            child: Text(turn.text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Tech.inkFaint, fontSize: 11.5, height: 1.5)),
          ),
        );
      default: // text（assistant）
        return Align(
          alignment: Alignment.centerLeft,
          child: TechFlowBorder(
            color: skin.primary,
            radius: 15,
            intensity: 0.6,
            child: Container(
              margin: const EdgeInsets.only(right: 44, top: 4, bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(15), topRight: Radius.circular(15),
                  bottomLeft: Radius.circular(3), bottomRight: Radius.circular(15),
                ),
                border: Border.all(color: skin.primary.withValues(alpha: 0.3), width: 0.8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MarkdownBody(
                    data: turn.text,
                    selectable: true,
                    styleSheet: MarkdownStyleSheet(
                      p: const TextStyle(color: Tech.ink, fontSize: 14, height: 1.5),
                      h1: const TextStyle(color: Tech.ink, fontSize: 17.5, fontWeight: FontWeight.w700),
                      h2: const TextStyle(color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700),
                      h3: const TextStyle(color: Tech.ink, fontSize: 14.5, fontWeight: FontWeight.w600),
                      code: TextStyle(color: skin.accent, fontSize: 12.5,
                          fontFamily: 'monospace', backgroundColor: const Color(0x14FFFFFF)),
                      codeblockDecoration: BoxDecoration(
                        color: const Color(0x0A000000),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                      ),
                    ),
                  ),
                  if (turn.streaming) const SizedBox(height: 4),
                  if (turn.streaming) const _BreathCursor(color: Tech.ink),
                ],
              ),
            ),
          ),
        );
    }
  }
}

/// 流式呼吸光标（text/thinking turn 仍在流式时显示）。
class _BreathCursor extends StatefulWidget {
  const _BreathCursor({required this.color});

  final Color color;

  @override
  State<_BreathCursor> createState() => _BreathCursorState();
}

class _BreathCursorState extends State<_BreathCursor>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 700))
        ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 0.15, end: 0.9).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
      child: Text('▍', style: TextStyle(color: widget.color, fontSize: 14, height: 1)),
    );
  }
}

/// 输入栏（复测 #16）：输入 + 语音 + 发送；流式中变打断。
class _AgyComposer extends StatefulWidget {
  const _AgyComposer({required this.connector, required this.skin, required this.onToast});

  final AgyConnectorClient connector;
  final PlatformSkin skin;
  final void Function(String) onToast;

  @override
  State<_AgyComposer> createState() => _AgyComposerState();
}

class _AgyComposerState extends State<_AgyComposer> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  AgyConnectorClient get connector => widget.connector;

  void _send() {
    final t = _input.text.trim();
    final sid = connector.activeSessionId;
    if (sid == null) {
      widget.onToast('先在左侧选择或新建一个会话');
      return;
    }
    if (connector.isStreaming(sid)) {
      connector.interrupt(sid);
      return;
    }
    if (t.isEmpty) return;
    connector.sendPrompt(sid, t);
    _input.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin;
    final sid = connector.activeSessionId;
    final streaming = sid != null && connector.isStreaming(sid);
    return Padding(
      padding: EdgeInsets.only(
        left: 12, right: 12,
        bottom: MediaQuery.paddingOf(context).bottom + 6,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: const Color(0xB30A0E24),
          border: Border.all(color: skin.accent.withValues(alpha: 0.3), width: 0.8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 5,
                style: const TextStyle(color: Tech.ink, fontSize: 13.5),
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: sid == null
                      ? '先在左侧选择或新建会话…'
                      : (streaming ? '回复中——发送即打断' : '向哈基米提问…'),
                  hintStyle: const TextStyle(color: Tech.inkFaint, fontSize: 11.5),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                ),
              ),
            ),
            const SizedBox(width: 6),
            BouncyPress(
              scale: 0.88,
              onTap: () async {
                await SkVoice.toggle(context, target: _input, platform: 'AG');
                if (mounted) setState(() {});
              },
              child: Container(
                width: 36,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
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
            const SizedBox(width: 6),
            BouncyPress(
              scale: 0.88,
              onTap: _send,
              child: Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: streaming ? Tech.warn.withValues(alpha: 0.85) : skin.accent.withValues(alpha: 0.85),
                ),
                child: Icon(
                    streaming ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                    color: Colors.white, size: 19),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════ 侧边栏（会话列表） ═══════════════════════════

/// 复测 #16：左侧会话列表（与 DSH/ZCode 范式对齐）——
/// 历史会话 + 活跃会话、按最近更新排序、活跃会话高亮、新会话/刷新。
class _AgySidebar extends StatelessWidget {
  const _AgySidebar({required this.connector, required this.ag, required this.onToast});

  final AgyConnectorClient connector;
  final AntigravityAdapter ag;
  final void Function(String) onToast;

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    final sessions = [...connector.sessions]
      ..sort((a, b) => (b.updatedAt ?? DateTime(0)).compareTo(a.updatedAt ?? DateTime(0)));
    final active = connector.activeSessionId;
    return Drawer(
      backgroundColor: const Color(0xF60A0E24),
      shape: const Border(right: BorderSide(color: Color(0x337C6BFF), width: 0.8)),
      child: SafeArea(
        child: Column(
          children: [
            // 头部：吉祥物 + 连接器状态
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Row(
                children: [
                  const SizedBox.square(
                    dimension: 40,
                    child: MascotMedia(mascot: Mascot.hachimi, size: 40, headOnly: true),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('会话',
                            style: TextStyle(
                                color: Tech.ink, fontSize: 17, fontWeight: FontWeight.w800)),
                        Text(
                          switch (connector.state) {
                            ConnectorState.ready => '连接器在线',
                            ConnectorState.connecting => '连接中…',
                            ConnectorState.needsAuth => 'token 失效——重连需重输',
                            ConnectorState.idle => '未连接连接器',
                          },
                          style: TextStyle(
                              color: connector.connected ? Tech.ok : Tech.inkDim, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  BouncyPress(
                    scale: 0.9,
                    onTap: () {
                      Navigator.pop(context);
                      connector.newSession();
                    },
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        gradient: LinearGradient(colors: [
                          skin.accent.withValues(alpha: 0.9),
                          skin.primary.withValues(alpha: 0.9),
                        ]),
                      ),
                      child: const Icon(Icons.add_rounded, size: 20, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
            // 快捷操作行
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Expanded(
                    child: _SideChip(
                      icon: Icons.refresh_rounded,
                      label: '刷新列表',
                      onTap: connector.connected
                          ? () {
                              connector.refreshSessions();
                              onToast('已请求会话列表');
                            }
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SideChip(
                      icon: Icons.open_in_new_rounded,
                      label: '打开工作台',
                      onTap: () async {
                        final r = await ag.openWorkbench();
                        onToast(r.ok ? '已拉起外部浏览器' : (r.error ?? '打开失败'));
                      },
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 18, color: Color(0x22FFFFFF)),
            // 会话列表
            Expanded(
              child: !connector.connected
                  ? Padding(
                      padding: const EdgeInsets.all(18),
                      child: Text('先连接 PC 端连接器（首页「连接器」卡），'
                          '会话列表会自动拉取',
                          style: const TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.6)),
                    )
                  : sessions.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(18),
                          child: Text('暂无会话——点右上「+」新建',
                              style: TextStyle(color: Tech.inkDim, fontSize: 12)),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          itemCount: sessions.length,
                          itemBuilder: (context, i) {
                            final s = sessions[i];
                            final isActive = s.id == active;
                            return _SessionTileAgy(
                              title: s.title,
                              updatedAt: s.updatedAt,
                              hasTranscript: connector.transcriptOf(s.id).isNotEmpty,
                              streaming: connector.isStreaming(s.id),
                              active: isActive,
                              accent: skin.accent,
                              onTap: () {
                                Navigator.pop(context);
                                connector.openSession(s.id);
                              },
                            );
                          },
                        ),
            ),
            // 底部：额度 + 断开
            if (connector.usage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                child: Row(
                  children: [
                    Icon(Icons.bolt_rounded, size: 14, color: skin.accent),
                    const SizedBox(width: 6),
                    Text('额度 5h ${connector.usage!.fiveHourPct}% · 周 ${connector.usage!.weekPct}%',
                        style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
              child: SizedBox(
                width: double.infinity,
                child: GlowButton(
                  label: connector.connected ? '断开连接器' : '去连接（首页连接器卡）',
                  icon: connector.connected ? Icons.link_off_rounded : Icons.cable_rounded,
                  color: connector.connected ? Tech.bad : skin.primary,
                  outlined: true,
                  onPressed: () {
                    Navigator.pop(context);
                    if (connector.connected) {
                      connector.disconnect();
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SideChip extends StatelessWidget {
  const _SideChip({required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return BouncyPress(
      scale: 0.95,
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: Colors.white.withValues(alpha: 0.05),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: onTap == null ? Tech.inkFaint : Tech.inkDim),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: onTap == null ? Tech.inkFaint : Tech.ink, fontSize: 11.5)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionTileAgy extends StatelessWidget {
  const _SessionTileAgy({
    required this.title,
    required this.updatedAt,
    required this.hasTranscript,
    required this.streaming,
    required this.active,
    required this.accent,
    required this.onTap,
  });

  final String title;
  final DateTime? updatedAt;
  final bool hasTranscript;
  final bool streaming;
  final bool active;
  final Color accent;
  final VoidCallback onTap;

  String get _time {
    final t = updatedAt;
    if (t == null || t.year <= 1) return '';
    final now = DateTime.now();
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    }
    return '${t.month}/${t.day}';
  }

  @override
  Widget build(BuildContext context) {
    return BouncyPress(
      scale: 0.97,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: active ? accent.withValues(alpha: 0.12) : Colors.white.withValues(alpha: 0.04),
          border: Border.all(
              color: active ? accent.withValues(alpha: 0.55) : Colors.white.withValues(alpha: 0.08),
              width: active ? 1 : 0.7),
        ),
        child: Row(
          children: [
            Icon(
              streaming ? Icons.autorenew_rounded : Icons.terminal_rounded,
              size: 15,
              color: streaming ? accent : Tech.inkDim,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: active ? Tech.ink : Tech.inkDim,
                          fontSize: 12.5,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
                  if (_time.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        hasTranscript ? '$_time · 已有内容' : _time,
                        style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5),
                      ),
                    ),
                ],
              ),
            ),
            if (streaming)
              SizedBox.square(
                dimension: 12,
                child: CircularProgressIndicator(strokeWidth: 1.4, color: accent),
              )
            else if (active)
              Icon(Icons.chevron_right_rounded, size: 15, color: accent),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════ 通用卡片（保留原范式） ═══════════════════════════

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

/// App 内快捷操作台：探测 / 打开工作台 / 复制与编辑实例 URL。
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

/// Antigravity 使用说明卡（可读性收进连接前的主页）。
/// 内容与 docs/phase0/16 同源。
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
            '侧栏选会话 / 新会话，流式回复、审批卡、发言（含语音输入）直接在 App 内操作。'
            'PC 重启后旧 token 失效，App 会提示重新输入。',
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
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Tech.warn.withValues(alpha: 0.1),
        border: Border.all(color: Tech.warn.withValues(alpha: 0.5), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.approval_rounded, size: 15, color: Tech.warn),
              const SizedBox(width: 7),
              Expanded(
                child: Text(approval.title,
                    style: const TextStyle(color: Tech.ink, fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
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
