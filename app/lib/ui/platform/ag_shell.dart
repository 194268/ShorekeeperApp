import 'dart:async';

import 'package:file_selector/file_selector.dart';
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
/// 视觉：官方欢迎页同款星空渐变（#060816 → #12245A）+ 紫蓝主色 + 粉内耳点缀。
///
/// 复测 #17 项 4（统一 CLI 路径）：**AG 唯一路径 = `agy acp` CLI 连接器**——
/// Custom Tabs 远控页面 / 探测操作台 / instance URL 配对全部移除（协议三层
/// 死结：Google 禁嵌入式 OAuth、登录态在 Chrome cookie、信令在本网络不可达），
/// 此前分散的功能（连接器、CLI 会话、历史、审批、模式切换）整合进这一个 Shell：
/// - **左侧边栏** = 会话列表（搜索 / 新会话 / 刷新 / 活跃高亮）+ 额度 + 断开；
/// - **对话流式区** = 会话转录气泡（user/text/thinking/step/system），
///   历史经 session/load 重放进转录，流式帧实时追加；
/// - **输入栏** = 附件（+）+ 语音（SkVoice，无引擎设备自动走 PC 引擎识别）
///   + 发送/打断（流式时变打断）+ 「模型·思考·模式」chip；
/// - **审批** = 顶部横幅卡（选项点按应答，绝不代答）；
/// - 连接器客户端由适配器唯一持有——连接跨页面持续，进页即用。
class AgShell extends StatefulWidget {
  const AgShell({super.key, required this.controller, this.initialSession});

  final AppController controller;

  /// 统一搜索深链：连接器就绪后自动打开的会话 id。
  final String? initialSession;

  @override
  State<AgShell> createState() => _AgShellState();
}

class _AgShellState extends State<AgShell> {
  AntigravityAdapter get ag => widget.controller.antigravity;
  AgyConnectorClient get _connector => ag.connector;
  bool _autoOpened = false;

  @override
  void initState() {
    super.initState();
    _connector.addListener(_maybeOpenInitial);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 连接存档在适配器 init/restoreOnBoot 已自动装配；这里只补
      // 「从未连接过但有存档」的兜底与深链打开。
      if (!_connector.connected &&
          _connector.state != ConnectorState.connecting &&
          _connector.savedUrl.isNotEmpty &&
          _connector.savedToken.isNotEmpty) {
        _connector.reconnectIfSaved();
      }
      _maybeOpenInitial();
    });
  }

  @override
  void dispose() {
    _connector.removeListener(_maybeOpenInitial);
    super.dispose();
  }

  /// 统一搜索深链：连接器就绪后打开目标会话一次。
  void _maybeOpenInitial() {
    final sid = widget.initialSession;
    if (_autoOpened ||
        sid == null ||
        !_connector.connected ||
        !mounted) {
      return;
    }
    _autoOpened = true;
    _connector.openSession(sid);
  }

  void _toast(String msg) {
    if (!mounted) return;
    SkToast.show(context, platform: 'AG', message: msg);
  }

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return TechBackground(
      skin: skin,
      // 复测 #3：星空细节层强度（0.62 太淡）——0.9。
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
                          AnimatedBuilder(
                            animation: _connector,
                            builder: (context, _) => Text(
                              '哈基米 · ${_connectorLabel()}',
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
        drawer: _AgySidebar(connector: _connector, onToast: _toast),
        body: TechFlowClock(
          child: AnimatedBuilder(
            animation: _connector,
            builder: (context, _) => _connector.connected
                ? _ConversationPane(
                    connector: _connector,
                    skin: skin,
                    onToast: _toast,
                  )
                : _ConnectorHome(connector: _connector, onToast: _toast),
          ),
        ),
      ),
    );
  }

  String _connectorLabel() => switch (_connector.state) {
        ConnectorState.ready => '连接器在线（agy acp）',
        ConnectorState.connecting => '连接器连接中…',
        ConnectorState.needsAuth => 'token 被拒——需重输',
        ConnectorState.idle => '未连接连接器',
      };
}

// ═══════════════════════════ 连接前主页（唯一路径 = 连接器） ═══════════════════════════

class _ConnectorHome extends StatefulWidget {
  const _ConnectorHome({required this.connector, required this.onToast});

  final AgyConnectorClient connector;
  final void Function(String) onToast;

  @override
  State<_ConnectorHome> createState() => _ConnectorHomeState();
}

class _ConnectorHomeState extends State<_ConnectorHome> {
  late final _url = TextEditingController(text: widget.connector.savedUrl);
  late final _token = TextEditingController(text: widget.connector.savedToken);
  late final _secret = TextEditingController(text: widget.connector.savedSecret);

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    _secret.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return TechScrollFeedback(
      color: skin.accent,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
                '手机是舷窗，agy acp 在 PC 上跑 —— 连接器是唯一的桥',
                textAlign: TextAlign.center,
                style: TextStyle(color: Tech.inkDim, fontSize: 12),
              ),
            ),
            const SizedBox(height: 18),
            _ConnectorForm(
              connector: widget.connector,
              url: _url,
              token: _token,
              secret: _secret,
              onToast: widget.onToast,
            ),
            const SizedBox(height: 14),
            const _AgyGuideCard(),
          ],
        ),
      ),
    );
  }
}

/// 连接器连接表单：URL/token/secret 持久化（loadSaved 预填 + 自动重连）。
/// #17 项 2：PC 端 token 固定持久化（~/.shorekeeper/agy-connector.json）——
/// token 只在首次启动后输一次，PC 重启直接自动重连；auth_denied 仅在显式
/// `--rotate-token` 吊销后出现（琥珀卡提示重输）。
class _ConnectorForm extends StatelessWidget {
  const _ConnectorForm({
    required this.connector,
    required this.url,
    required this.token,
    required this.secret,
    required this.onToast,
  });

  final AgyConnectorClient connector;
  final TextEditingController url;
  final TextEditingController token;
  final TextEditingController secret;
  final void Function(String) onToast;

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
                child: Text('连接器 · agy acp（唯一路径）',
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
          const Text(
            'PC 侧：node tooling/agy_connector.js --cwd D:\\你的项目'
            '（首次启动打印 token 并持久化——此后重启不变）。',
            style: TextStyle(color: Tech.inkDim, fontSize: 11, height: 1.5),
          ),
          // token 被拒（显式吊销）——不再是静默失败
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
                      connector.error ?? 'token 被拒——请重新输入',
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
            controller: url,
            keyboardType: TextInputType.url,
            style: const TextStyle(color: Tech.ink, fontSize: 12.5),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.lan_outlined, size: 17),
              hintText: 'ws://<tailscale-ip>:9471/agy',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: token,
            obscureText: true,
            style: const TextStyle(color: Tech.ink, fontSize: 12.5),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.key_rounded, size: 17),
              hintText: 'token（固定——首次输一次，PC 重启免输）',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: secret,
            obscureText: true,
            style: const TextStyle(color: Tech.ink, fontSize: 12.5),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.enhanced_encryption_outlined, size: 17),
              hintText: '加密 secret（可选——连接器 --secret 启用时必填）',
            ),
          ),
          const SizedBox(height: 10),
          GlowButton(
            label: connector.connected ? '已连接' : '连接连接器',
            icon: Icons.cable_rounded,
            color: skin.primary,
            expand: true,
            onPressed: connector.connected
                ? null
                : () {
                    final u = url.text.trim();
                    final t = token.text.trim();
                    if (u.isEmpty) {
                      onToast('先填连接器 URL');
                      return;
                    }
                    if (t.isEmpty) {
                      onToast('先填 token（PC 端首次启动打印，固定不变）');
                      return;
                    }
                    connector.connect(u, t, secret: secret.text);
                  },
          ),
        ],
      ),
    );
  }
}

/// AG 使用说明卡（#17 精简为 CLI 连接器单路线；内容与 docs/phase0/16 同源）。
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
                child: Text('如何使用（agy acp 连接器 · 唯一路径）',
                    style: TextStyle(
                        color: Tech.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            '① PC：安装 Antigravity CLI 并登录 —— '
            'curl -fsSL https://antigravity.google/cli/install.sh | bash，'
            '然后 agy login；\n'
            '② PC：启动守岸人连接器（仓库 tooling/agy_connector.js，零依赖'
            ' Node 单文件）：\n'
            '    node tooling/agy_connector.js --cwd D:\\你的项目\n'
            '    首次启动生成 token 并持久化到 ~/.shorekeeper/agy-connector.json'
            '（此后重启不变）；--rotate-token 吊销重发；--secret <口令> 开加密；\n'
            '③ 手机（同一 Tailscale/LAN）：上方填 ws://<PC 的 Tailscale IP>:9471/agy '
            '+ token（+ secret）→ 连接。token 记住一次即可，PC 重启自动重连。\n'
            '连接后：侧栏会话列表 / 新会话 / 流式回复 / 审批卡 / 文件上传 / '
            '模型·思考·模式切换 / 发言（含语音）全部在 App 内。',
            style: TextStyle(color: Tech.inkDim, fontSize: 11.5, height: 1.55),
          ),
          const SizedBox(height: 10),
          const Text(
            '边界：agy 二进制与凭据只在 PC——连接器必须先在 PC 上跑起来'
            '（协议契约与逐帧说明见 docs/phase0/16 与 tooling/ 脚本头注释）。',
            style: TextStyle(color: Tech.inkDim, fontSize: 11.5, height: 1.55),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════ 连接后：对话范式 ═══════════════════════════

class _ConversationPane extends StatefulWidget {
  const _ConversationPane({required this.connector, required this.skin, required this.onToast});

  final AgyConnectorClient connector;
  final PlatformSkin skin;
  final void Function(String) onToast;

  @override
  State<_ConversationPane> createState() => _ConversationPaneState();
}

class _ConversationPaneState extends State<_ConversationPane> {
  // #18：转录长按菜单「编辑后重发」要填 composer 输入框——GlobalKey 直达。
  final _composerKey = GlobalKey<_AgyComposerState>();

  AgyConnectorClient get connector => widget.connector;
  PlatformSkin get skin => widget.skin;
  void Function(String) get onToast => widget.onToast;

  /// #18 项 5：编辑后重发——把用户消息填回输入框（修改后发送；ACP 没有
  /// 历史截断接口，发送的是新消息，原回合保留在上下文——提示里如实说明）。
  void _editResend(AgyTurn turn) {
    _composerKey.currentState?.prefill(turn.text);
    onToast('已填入输入框——修改后发送（将作为新消息，原回合保留）');
  }

  /// #18 项 5：重新回复——找到该回复前最近的一条用户消息重发（ACP 无
  /// retry 接口；同上，作为新消息发送）。
  void _regenerate(String sid, AgyTurn assistantTurn) {
    final turns = connector.transcriptOf(sid);
    final i = turns.indexOf(assistantTurn);
    if (i < 0) return;
    for (var k = i - 1; k >= 0; k--) {
      if (turns[k].kind == 'user') {
        final text = turns[k].text.trim();
        if (text.isEmpty) return;
        connector.sendPrompt(sid, text);
        onToast('已重发上一条提问——等待新回复（原回合保留在上下文中）');
        return;
      }
    }
    onToast('找不到这条回复对应的提问');
  }

  @override
  Widget build(BuildContext context) {
    final sid = connector.activeSessionId;
    return Column(
      children: [
        // 审批横幅（与其他平台同范式——审批卡置顶、点按应答）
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
              : _AgyTranscript(
                  connector: connector,
                  sessionId: sid,
                  skin: skin,
                  onEditResend: _editResend,
                  onRegenerate: (t) => _regenerate(sid, t),
                ),
        ),
        // 输入栏（附件 + 语音 + 发送/打断 + 配置 chip）
        _AgyComposer(
          key: _composerKey,
          connector: connector,
          skin: skin,
          onToast: onToast,
        ),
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

/// 会话转录流：turn 帧气泡。reverse ListView 天然贴底。
class _AgyTranscript extends StatelessWidget {
  const _AgyTranscript({
    required this.connector,
    required this.sessionId,
    required this.skin,
    required this.onEditResend,
    required this.onRegenerate,
  });

  final AgyConnectorClient connector;
  final String sessionId;
  final PlatformSkin skin;
  final void Function(AgyTurn) onEditResend;
  final void Function(AgyTurn) onRegenerate;

  @override
  Widget build(BuildContext context) {
    final turns = connector.transcriptOf(sessionId).reversed.toList();
    final loading = connector.isHistoryLoading(sessionId);
    final awaiting = connector.isAwaitingReply(sessionId) &&
        !connector.isStreaming(sessionId);
    final banner = loading || awaiting;
    return TechScrollFeedback(
      color: skin.accent,
      child: ListView.builder(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        itemCount: turns.length + (banner ? 1 : 0),
        itemBuilder: (context, i) {
          if (banner && i == 0) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Center(
                // #18 项 3：历史重放中 / 等待回复中——发送后不再毫无动静。
                child: banner && loading
                    ? const _HistoryLoadingChip()
                    : _AwaitingReplyChip(
                        color: skin.accent,
                        since: connector.awaitingSince(sessionId),
                      ),
              ),
            );
          }
          final idx = banner ? i - 1 : i;
          return _AgyTurnBubble(
            turn: turns[idx],
            skin: skin,
            onEditResend: turns[idx].kind == 'user' ? () => onEditResend(turns[idx]) : null,
            onRegenerate: turns[idx].kind == 'text' ? () => onRegenerate(turns[idx]) : null,
          );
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

/// #18 项 3：「正在回复…·N 秒」呼吸指示（prompt 已发、agent 尚无输出帧）。
/// 连接器的 turn_state 帧 / turn_end / 看门狗系统帧都会收束它。
class _AwaitingReplyChip extends StatefulWidget {
  const _AwaitingReplyChip({required this.color, this.since});

  final Color color;
  final DateTime? since;

  @override
  State<_AwaitingReplyChip> createState() => _AwaitingReplyChipState();
}

class _AwaitingReplyChipState extends State<_AwaitingReplyChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 800))
        ..repeat(reverse: true);
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) {
    if (mounted) setState(() {});
  });

  @override
  void dispose() {
    _tick.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final secs = widget.since == null
        ? null
        : DateTime.now().difference(widget.since!).inSeconds;
    return FadeTransition(
      opacity: Tween(begin: 0.45, end: 1.0).animate(
          CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 10,
            child: CircularProgressIndicator(strokeWidth: 1.3, color: widget.color),
          ),
          const SizedBox(width: 7),
          Text(secs == null ? '正在回复…' : '正在回复… · $secs 秒',
              style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
        ],
      ),
    );
  }
}

/// turn 气泡：user 右侧 / text 左侧 Markdown / thinking 暗色 / step 步骤条 /
/// system 居中说明。#18 项 5：user/text 长按菜单（复制 / 编辑后重发 / 重新回复）。
class _AgyTurnBubble extends StatelessWidget {
  const _AgyTurnBubble({
    required this.turn,
    required this.skin,
    this.onEditResend,
    this.onRegenerate,
  });

  final AgyTurn turn;
  final PlatformSkin skin;
  final VoidCallback? onEditResend;
  final VoidCallback? onRegenerate;

  void _menu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                turn.text.length > 60 ? '${turn.text.substring(0, 60)}…' : turn.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Tech.inkFaint, fontSize: 11.5),
              ),
            ),
            _tile(ctx, Icons.copy_rounded, '复制', () async {
              await Clipboard.setData(ClipboardData(text: turn.text));
              if (ctx.mounted) Navigator.pop(ctx);
            }),
            if (onEditResend != null)
              _tile(ctx, Icons.edit_rounded, '编辑后重发', () {
                Navigator.pop(ctx);
                onEditResend!();
              }),
            if (onRegenerate != null)
              _tile(ctx, Icons.refresh_rounded, '重新回复', () {
                Navigator.pop(ctx);
                onRegenerate!();
              }),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext ctx, IconData icon, String label, VoidCallback onTap,
      {bool enabled = true}) {
    return ListTile(
      dense: true,
      enabled: enabled,
      leading: Icon(icon, size: 19, color: enabled ? skin.accent : Tech.inkFaint),
      title: Text(label, style: const TextStyle(color: Tech.ink, fontSize: 13.5)),
      onTap: enabled ? onTap : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    switch (turn.kind) {
      case 'user':
        return Align(
          alignment: Alignment.centerRight,
          child: GestureDetector(
            onLongPress: () => _menu(context),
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
          ),
        );
      case 'thinking':
        return Align(
          alignment: Alignment.centerLeft,
          child: GestureDetector(
            onLongPress: () => _menu(context),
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
          child: GestureDetector(
            onLongPress: () => _menu(context),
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

/// 输入栏：附件（+）+ 语音 + 发送/打断 + 「模型·思考·模式」chip 行。
class _AgyComposer extends StatefulWidget {
  const _AgyComposer({
    super.key,
    required this.connector,
    required this.skin,
    required this.onToast,
  });

  final AgyConnectorClient connector;
  final PlatformSkin skin;
  final void Function(String) onToast;

  @override
  State<_AgyComposer> createState() => _AgyComposerState();
}

class _AgyComposerState extends State<_AgyComposer> {
  final _input = TextEditingController();
  final _pending = <AgyPendingAttachment>[];
  bool _picking = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  AgyConnectorClient get connector => widget.connector;

  /// #18 项 5：转录长按「编辑后重发」——填回输入框并聚焦。
  void prefill(String text) {
    _input
      ..text = text
      ..selection = TextSelection.collapsed(offset: text.length);
  }

  /// 回合进行中（流式 or 已发送但 agent 尚无输出）——发送钮此时是打断。
  bool _busy(String sid) =>
      connector.isStreaming(sid) || connector.isAwaitingReply(sid);

  void _send() {
    final t = _input.text.trim();
    final sid = connector.activeSessionId;
    if (sid == null) {
      widget.onToast('先在左侧选择或新建一个会话');
      return;
    }
    if (_busy(sid)) {
      connector.interrupt(sid);
      return;
    }
    if (t.isEmpty && _pending.isEmpty) return;
    connector.sendPrompt(sid, t, attachments: _pending);
    _input.clear();
    setState(() => _pending.clear());
  }

  Future<void> _pickAttachment() async {
    if (_picking) return;
    _picking = true;
    try {
      final file = await openFile();
      if (file == null) return;
      if (_pending.length >= AgyConnectorClient.maxAttachments) {
        widget.onToast('单条消息最多 ${AgyConnectorClient.maxAttachments} 个附件');
        return;
      }
      final bytes = await file.readAsBytes();
      if (bytes.length > AgyConnectorClient.maxAttachmentBytes) {
        widget.onToast(
            '文件超过 ${AgyConnectorClient.maxAttachmentBytes ~/ (1024 * 1024)}MB 上限（ACP 帧内联传输）');
        return;
      }
      setState(() => _pending.add(AgyPendingAttachment(
          name: file.name, mime: '', bytes: bytes)));
    } catch (e) {
      widget.onToast('读取文件失败：$e');
    } finally {
      _picking = false;
      if (mounted) setState(() {});
    }
  }

  /// 「模型 · 思考 · 模式」sheet（#17 项 3）。
  Future<void> _showConfigSheet() async {
    final sid = connector.activeSessionId;
    if (sid == null) {
      widget.onToast('先在左侧选择或新建一个会话');
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _ConfigSheet(connector: connector, sessionId: sid),
    );
  }

  String _configChipLabel() {
    final sid = connector.activeSessionId;
    if (sid == null) return '模型 · 思考 · 模式';
    final opts = connector.configOf(sid);
    final modes = connector.modesOf(sid);
    final parts = <String>[];
    // 当前值摘要：模型 / 思考取 config options，模式取 modes。
    for (final cat in const ['model', 'thought_level']) {
      for (final o in opts.where((x) => x.category == cat && x.isSelect)) {
        final cur = o.options.where((c) => c.value == o.currentValue).firstOrNull2;
        if (cur != null) parts.add(cur.name);
        break;
      }
    }
    if (modes != null && modes.currentModeId.isNotEmpty) {
      final m = modes.availableModes
          .where((x) => x.id == modes.currentModeId)
          .firstOrNull2;
      parts.add(m?.name ?? modes.currentModeId);
    }
    return parts.isEmpty ? '模型 · 思考 · 模式' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin;
    final sid = connector.activeSessionId;
    // #18 项 3：等待回复期同样切换到打断态（回合确实已在 agent 侧进行）
    final streaming = sid != null && _busy(sid);
    return Padding(
      padding: EdgeInsets.only(
        left: 12, right: 12,
        bottom: MediaQuery.paddingOf(context).bottom + 6,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 附件 chips
          if (_pending.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final a in _pending)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: skin.accent.withValues(alpha: 0.12),
                        border: Border.all(color: skin.accent.withValues(alpha: 0.45), width: 0.7),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_isImage(a.name) ? Icons.image_rounded : Icons.insert_drive_file_rounded,
                              size: 12, color: skin.accent),
                          const SizedBox(width: 5),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 130),
                            child: Text(a.name,
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Tech.ink, fontSize: 11)),
                          ),
                          const SizedBox(width: 5),
                          GestureDetector(
                            onTap: () => setState(() => _pending.remove(a)),
                            child: const Icon(Icons.close_rounded, size: 13, color: Tech.inkDim),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          // 配置 chip 行（对齐 ZCode composer 范式）
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                BouncyPress(
                  scale: 0.94,
                  onTap: _showConfigSheet,
                  child: Container(
                    height: 26,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: Colors.white.withValues(alpha: 0.05),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.7),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.tune_rounded, size: 13, color: skin.accent),
                        const SizedBox(width: 5),
                        AnimatedBuilder(
                          animation: connector,
                          builder: (context, _) => Text(_configChipLabel(),
                              style: const TextStyle(color: Tech.inkDim, fontSize: 11)),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: const Color(0xB30A0E24),
              border: Border.all(color: skin.accent.withValues(alpha: 0.3), width: 0.8),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // 附件（+）
                BouncyPress(
                  scale: 0.88,
                  onTap: _pickAttachment,
                  child: Container(
                    width: 34,
                    height: 38,
                    alignment: Alignment.center,
                    child: Icon(Icons.add_circle_outline_rounded,
                        size: 21, color: Tech.inkDim),
                  ),
                ),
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
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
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
        ],
      ),
    );
  }

  static bool _isImage(String name) =>
      RegExp(r'\.(png|jpe?g|gif|webp|bmp)$', caseSensitive: false).hasMatch(name);
}

extension _FirstOrNull2<T> on Iterable<T> {
  T? get firstOrNull2 => isEmpty ? null : first;
}

/// 「模型 · 思考 · 模式」sheet：ACP config options（category 分节）+ 执行模式。
/// Agent 未声明 → 明示「ACP 未暴露」；布尔选项点按切换；select 项点按下发。
class _ConfigSheet extends StatelessWidget {
  const _ConfigSheet({required this.connector, required this.sessionId});

  final AgyConnectorClient connector;
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.66),
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: const Color(0xF70A1730),
          border: Border.all(color: const Color(0x337C6BFF), width: 0.8),
        ),
        child: AnimatedBuilder(
          animation: connector,
          builder: (context, _) {
            final opts = connector.configOf(sessionId);
            final modes = connector.modesOf(sessionId);
            final selects = opts.where((o) => o.isSelect).toList();
            final bools = opts.where((o) => o.isBoolean).toList();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.tune_rounded, size: 16, color: Tech.inkDim),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('模型 · 思考 · 模式',
                          style: TextStyle(
                              color: Tech.ink, fontSize: 14.5,
                              fontWeight: FontWeight.w700)),
                    ),
                    Text('会话 ${sessionId.substring(0, sessionId.length > 8 ? 8 : sessionId.length)}…',
                        style: const TextStyle(color: Tech.inkFaint, fontSize: 10)),
                  ],
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      // 执行模式（ACP modes）
                      if (modes != null && modes.availableModes.isNotEmpty) ...[
                        const _SectionTitle('执行模式'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final m in modes.availableModes)
                              _ChoiceChip(
                                label: m.name,
                                selected: m.id == modes.currentModeId,
                                onTap: () => connector.setMode(sessionId, m.id),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      // config options 按类别分节（model / thought_level / …）
                      for (final o in selects) ...[
                        _SectionTitle(
                            '${o.categoryLabel}${o.category.isEmpty ? "（${o.id}）" : ""}'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final c in o.options)
                              _ChoiceChip(
                                label: c.name,
                                selected: c.value == o.currentValue,
                                onTap: () => connector.setConfig(sessionId, o.id, c.value),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      for (final o in bools)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(o.name,
                              style: const TextStyle(color: Tech.ink, fontSize: 13)),
                          trailing: Switch(
                            value: o.currentValue == true,
                            activeColor: PlatformSkin.ag.accent,
                            onChanged: (_) => connector.setConfig(
                                sessionId, o.id, o.currentValue != true,
                                isBoolean: true),
                          ),
                        ),
                      if (modes == null && selects.isEmpty && bools.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 18),
                          child: Center(
                            child: Text(
                              '当前 Agent 未通过 ACP 暴露模型/思考/模式选项\n'
                              '（session/new 未返回 configOptions / modes）——\n'
                              '执行模式请用 PC 端 agy 终端调整',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.6),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 7),
      child: Text(text,
          style: const TextStyle(
              color: Tech.inkDim, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    return BouncyPress(
      scale: 0.94,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected
              ? skin.accent.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.05),
          border: Border.all(
              color: selected
                  ? skin.accent.withValues(alpha: 0.6)
                  : Colors.white.withValues(alpha: 0.14),
              width: selected ? 1 : 0.7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              Icon(Icons.check_rounded, size: 13, color: skin.accent),
              const SizedBox(width: 4),
            ],
            Text(label,
                style: TextStyle(
                    color: selected ? Tech.ink : Tech.inkDim,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════ 侧边栏（会话列表 + 搜索） ═══════════════════════════

/// 左侧会话列表（#17 补搜索框）：标题与转录全文本地过滤 + 新会话/刷新 +
/// 额度/用量行 + 断开。
class _AgySidebar extends StatefulWidget {
  const _AgySidebar({required this.connector, required this.onToast});

  final AgyConnectorClient connector;
  final void Function(String) onToast;

  @override
  State<_AgySidebar> createState() => _AgySidebarState();
}

class _AgySidebarState extends State<_AgySidebar> {
  String _q = '';

  AgyConnectorClient get connector => widget.connector;

  List<AgySession> get _filtered {
    final all = [...connector.sessions]
      ..sort((a, b) => (b.updatedAt ?? DateTime(0)).compareTo(a.updatedAt ?? DateTime(0)));
    if (_q.trim().isEmpty) return all;
    final lq = _q.trim().toLowerCase();
    bool hit(AgySession s) {
      if (s.title.toLowerCase().contains(lq) || s.id.toLowerCase().contains(lq)) return true;
      // 转录全文（已打开过的会话）也算命中——跨平台搜索同款语义。
      return connector.transcriptOf(s.id).any((t) => t.text.toLowerCase().contains(lq));
    }
    return all.where(hit).toList();
  }

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.ag;
    final sessions = _filtered;
    final active = connector.activeSessionId;
    return Drawer(
      backgroundColor: const Color(0xF60A0E24),
      shape: const Border(right: BorderSide(color: Color(0x337C6BFF), width: 0.8)),
      child: SafeArea(
        child: Column(
          children: [
            // 头部：吉祥物 + 连接器状态 + 新会话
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
                            ConnectorState.needsAuth => 'token 被拒——重连需重输',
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
            // 搜索 + 刷新
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
              child: TextField(
                onChanged: (v) => setState(() => _q = v),
                style: const TextStyle(color: Tech.ink, fontSize: 12.5),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.manage_search_rounded, size: 17),
                  hintText: '搜索会话（标题与内容）…',
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.05),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: _SideChip(
                      icon: Icons.refresh_rounded,
                      label: '刷新列表',
                      onTap: connector.connected
                          ? () {
                              connector.refreshSessions();
                              widget.onToast('已请求会话列表');
                            }
                          : null,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 14, color: Color(0x22FFFFFF)),
            // 会话列表
            Expanded(
              child: !connector.connected
                  ? Padding(
                      padding: const EdgeInsets.all(18),
                      child: Text('先连接 PC 端连接器（断开时可见「连接器」卡），'
                          '会话列表会自动拉取',
                          style: const TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.6)),
                    )
                  : sessions.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(18),
                          child: Text(
                              _q.isEmpty
                                  ? '暂无会话——点右上「+」新建'
                                  : '没有匹配「$_q」的会话',
                              style: const TextStyle(color: Tech.inkDim, fontSize: 12)),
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
                              streaming: connector.isStreaming(s.id) ||
                                  connector.isAwaitingReply(s.id),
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
            // 底部：额度/用量 + 断开
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: AnimatedBuilder(
                animation: connector,
                builder: (context, _) {
                  final u = connector.usage;
                  final t = connector.contextTokens;
                  final parts = <String>[];
                  if (u != null) parts.add('额度 5h ${u.fiveHourPct}% · 周 ${u.weekPct}%');
                  if (t != null) {
                    final pct = (t.used * 100 / t.size).clamp(0, 100).toStringAsFixed(0);
                    parts.add('上下文 $pct%');
                  }
                  if (parts.isEmpty) {
                    return Text('（额度由 PC 端 agy usage 轮询上报，5 分钟一次）',
                        style: TextStyle(
                            color: Tech.inkFaint.withValues(alpha: 0.8), fontSize: 10.5));
                  }
                  return Row(
                    children: [
                      Icon(Icons.bolt_rounded, size: 14, color: skin.accent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(parts.join(' · '),
                            style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
                      ),
                    ],
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
              child: SizedBox(
                width: double.infinity,
                child: GlowButton(
                  label: connector.connected ? '断开连接器' : '去连接（断开时见连接器卡）',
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

/// 审批横幅卡（点按应答，绝不代答）。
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
