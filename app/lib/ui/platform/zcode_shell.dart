import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:zcode_client/zcode_client.dart';

import '../../adapters/zcode_adapter.dart';
import '../../adapters/zcode_v4_state.dart';
import '../../design/effects.dart';
import '../../design/flow_border.dart';
import '../../design/tech_background.dart';
import '../../design/tech_theme.dart';
import '../../state/app_controller.dart';
import '../mascot_media.dart';
import '../mascots.dart';
import '../portal_button.dart';

/// ZCode 平台 Shell —— 「黑猫狐狸娘」GLM 娘的墨黑领域。
///
/// 视觉：墨黑白三色（ZInk 体系），白为光、天蓝作唯一点缀、零彩色污染。
/// 交互骨架独立于 DSH：会话走顶部横向墨轨（非抽屉），返航走 [PortalButton]。
/// 功能参考 zcoderemote（docs/phase0/11）：配对 / JWT 登录 / 设备管理 /
/// 会话列表 / V4 流式行 / 工具卡 / 审批与提问 / 队列 / 模型与思考等级 /
/// 子智能体 / 后台任务。
class ZcodeShell extends StatefulWidget {
  const ZcodeShell({super.key, required this.controller, this.initialSession});

  final AppController controller;

  /// 统一搜索深链：登录态可用时直接打开的会话 id。
  final String? initialSession;

  @override
  State<ZcodeShell> createState() => _ZcodeShellState();
}

class _ZcodeShellState extends State<ZcodeShell> {
  ZcodeAdapter get zc => widget.controller.zcode;
  StreamSubscription<AgentEvent>? _sub;

  String? _active; // 当前打开的 V4 会话

  @override
  void initState() {
    super.initState();
    _active = widget.initialSession;
    if (_active != null) zc.openSession(_active!);
    _sub = zc.events.listen((e) {
      if (e is SessionStateEvent && e.status == SessionStatus.completed && mounted) {
        setState(() {}); // 行状态翻转（complete/interrupted）触发重绘
      } else if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
  }

  @override
  Widget build(BuildContext context) {
    return TechBackground(
      skin: PlatformSkin.zcode,
      intensity: 0.42,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: _chrome(),
        body: TechFlowClock(
        child: ValueListenableBuilder(
          valueListenable: zc.status,
          builder: (context, status, _) {
            final logged = status.auth == AuthState.authenticated || zc.hasJwt;
            if (!logged) return _LoginView(controller: widget.controller, onToast: _toast);
            return _WorkspaceView(
              controller: widget.controller,
              onToast: _toast,
              active: _active,
              setActive: (s) => setState(() => _active = s),
            );
          },
        ),
        ),
      ),
    );
  }

  PreferredSizeWidget _chrome() {
    return PreferredSize(
      preferredSize: const Size.fromHeight(56),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xD908090A), Color(0x9908090A)],
          ),
          border: Border(bottom: BorderSide(color: Color(0x22FFFFFF), width: 0.6)),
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
                    color: Colors.white.withValues(alpha: 0.06),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 1),
                  ),
                  child: MascotMedia(mascot: Mascot.catfox, size: 34, headOnly: true),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('ZCode', style: TextStyle(
                          color: Color(0xFFF2F2F3), fontSize: 17, fontWeight: FontWeight.w800,
                          letterSpacing: 0.5)),
                      ValueListenableBuilder(
                        valueListenable: zc.status,
                        builder: (context, s, _) => Text(
                          s.link == LinkState.connected ? '墨狐在线 · ${s.detail ?? '远控已接' }' : '墨狐守夜中 · ${s.detail ?? '未连接'}',
                          maxLines: 1,
                          style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
                const PortalButton(color: Colors.white70),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 登录视图：配对 URL / z.ai JWT / OAuth 引导
// ═══════════════════════════════════════════════════════════════════════════

class _LoginView extends StatefulWidget {
  const _LoginView({required this.controller, required this.onToast});

  final AppController controller;
  final void Function(String) onToast;

  @override
  State<_LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<_LoginView> {
  final _url = TextEditingController();
  final _jwt = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    _jwt.dispose();
    super.dispose();
  }

  Future<void> _loginUrl() async {
    final t = _url.text.trim();
    if (t.isEmpty) return;
    final uri = Uri.tryParse(t);
    if (uri == null) return widget.onToast('URL 无法解析');
    setState(() => _busy = true);
    final r = await widget.controller.loginZcode(uri);
    setState(() => _busy = false);
    widget.onToast(r.ok ? '配对成功' : '配对失败：${r.error ?? '?'}');
  }

  Future<void> _loginJwt() async {
    final t = _jwt.text.trim();
    if (t.isEmpty) return;
    setState(() => _busy = true);
    final r = await widget.controller.zcodeLoginJwt(t);
    setState(() => _busy = false);
    widget.onToast(r.ok ? 'JWT 已注入并重连' : 'JWT 连接失败：${r.error ?? '?'}');
  }

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.zcode;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(26),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: Colors.white.withValues(alpha: 0.035),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 118,
                height: 118,
                child: MascotMedia(mascot: Mascot.catfox, size: 118),
              ),
              const SizedBox(height: 8),
              const Center(
                child: Text('ZCode · 黑猫狐狸娘',
                    style: TextStyle(color: Color(0xFFF2F2F3), fontSize: 19, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 4),
              const Center(
                child: Text('墨黑为底，白狐守夜 —— 远程操控桌面端 ZCode',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Tech.inkDim, fontSize: 12)),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                style: const TextStyle(color: Tech.ink, fontSize: 13),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.qr_code_rounded, size: 19),
                  hintText: '粘贴远控配对 URL（/remote/v4?sid=…）',
                ),
              ),
              const SizedBox(height: 8),
              GlowButton(
                label: _busy ? '配对中…' : '配对',
                icon: Icons.link_rounded,
                color: Colors.white,
                expand: true,
                busy: _busy,
                onPressed: _loginUrl,
              ),
              const Divider(height: 26, color: Color(0x22FFFFFF)),
              const Text('或用 z.ai JWT（浏览器登录 z.ai 后取 localStorage 键 zcodejwttoken）',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 11, height: 1.4)),
              const SizedBox(height: 8),
              TextField(
                controller: _jwt,
                obscureText: true,
                style: const TextStyle(color: Tech.ink, fontSize: 12.5),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.key_rounded, size: 19),
                  hintText: 'eyJhbGciOi…',
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: GlowButton(
                      label: '注入 JWT',
                      icon: Icons.login_rounded,
                      color: skin.accent,
                      outlined: true,
                      onPressed: _loginJwt,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GlowButton(
                      label: '打开 z.ai 登录',
                      icon: Icons.open_in_new_rounded,
                      color: Colors.white,
                      outlined: true,
                      onPressed: () => widget.controller.openZaiLogin(),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 工作区视图：墨轨会话条 + 对话流
// ═══════════════════════════════════════════════════════════════════════════

class _WorkspaceView extends StatelessWidget {
  const _WorkspaceView({
    required this.controller,
    required this.onToast,
    required this.active,
    required this.setActive,
  });

  final AppController controller;
  final void Function(String) onToast;
  final String? active;
  final ValueChanged<String?> setActive;

  ZcodeAdapter get zc => controller.zcode;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final sessions = controller.sessions.where((s) => s.platform == AgentPlatform.zcode).toList();
        return Column(
          children: [
            _SessionRail(
              sessions: sessions,
              active: active,
              zc: zc,
              onOpen: (s) {
                setActive(s.sessionId);
                zc.openSession(s.sessionId);
              },
              onNew: () async {
                // V4 无「新建」命令：从空对话直接发送即可（桌面端会自动建会话）。
                setActive(null);
                onToast('直接在下方输入框发送即可开始新对话');
              },
              onDevices: () => _showDevices(context, controller),
              onSubagents: () => _showSubagents(context, active, zc),
              onDiagnostics: () => _showLinkDiagnostics(context, zc),
            ),
            Expanded(
              child: active == null
                  ? _EmptyChat(zc: zc)
                  : _V4ChatView(
                      controller: controller,
                      sessionId: active!,
                      onToast: onToast,
                    ),
            ),
          ],
        );
      },
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 墨轨（横向会话条）
// ═══════════════════════════════════════════════════════════════════════════

class _SessionRail extends StatelessWidget {
  const _SessionRail({
    required this.sessions,
    required this.active,
    required this.zc,
    required this.onOpen,
    required this.onNew,
    required this.onDevices,
    required this.onSubagents,
    required this.onDiagnostics,
  });

  final List<AgentSessionSummary> sessions;
  final String? active;
  final ZcodeAdapter zc;
  final ValueChanged<AgentSessionSummary> onOpen;
  final VoidCallback onNew;
  final VoidCallback onDevices;
  final VoidCallback onSubagents;
  final VoidCallback onDiagnostics;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x1AFFFFFF), width: 0.6)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              children: [
                for (final s in sessions)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _RailChip(
                      label: s.title.isEmpty ? '未命名' : s.title,
                      active: s.sessionId == active,
                      running: s.status == SessionStatus.running,
                      onTap: () => onOpen(s),
                    ),
                  ),
                // 空列表时显示引导链实时阶段（而不是误导性的「尚无会话」）
                if (sessions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Center(
                      child: AnimatedBuilder(
                        animation: zc,
                        builder: (context, _) {
                          final label = _linkPhaseLabel(zc);
                          return Row(children: [
                            if (zc.linkPhase != 'ready' &&
                                zc.linkPhase != 'failed' &&
                                zc.linkPhase != 'idle') ...[
                              const SizedBox(
                                width: 10,
                                height: 10,
                                child: CircularProgressIndicator(
                                    strokeWidth: 1.4, color: Color(0xFF38BDF8)),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Text(label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: zc.linkPhase == 'failed'
                                        ? Tech.warn
                                        : Tech.inkFaint,
                                    fontSize: 11.5)),
                          ]);
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
          _RailIcon(icon: Icons.troubleshoot_rounded, tip: '链路诊断', onTap: onDiagnostics),
          _RailIcon(icon: Icons.add_comment_outlined, tip: '新对话', onTap: onNew),
          _RailIcon(icon: Icons.account_tree_outlined, tip: '子智能体', onTap: onSubagents),
          _RailIcon(icon: Icons.devices_other_rounded, tip: '设备', onTap: onDevices),
        ],
      ),
    );
  }
}

/// 引导链阶段的用户可读文案（idle / relay / bootstrap / bridge / handshake /
/// ready / failed，见 [ZcodeAdapter.linkPhase]）。
String _linkPhaseLabel(ZcodeAdapter zc) => switch (zc.linkPhase) {
      'bootstrap' => 'relay 已配对 · 正在引导工作区…',
      'bridge' => zc.linkPhaseDetail ?? '正在建立工作区桥…',
      'handshake' => '正在握手会话协议…',
      'relay' => zc.linkPhaseDetail ?? '链路重连中…',
      'failed' => zc.linkPhaseDetail ?? '连接失败',
      'ready' => '已连接 · 桌面端暂无会话，直接发送开始',
      _ => '未连接',
    };

class _RailChip extends StatelessWidget {
  const _RailChip({
    required this.label,
    required this.active,
    required this.running,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool running;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return BouncyPress(
      scale: 0.93,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: active ? Colors.white.withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.05),
          border: Border.all(
              color: active ? Colors.white.withValues(alpha: 0.55) : Colors.white.withValues(alpha: 0.13),
              width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (running) ...[
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF38BDF8)),
              ),
              const SizedBox(width: 6),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: active ? Colors.white : Tech.inkDim,
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500)),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailIcon extends StatelessWidget {
  const _RailIcon({required this.icon, required this.tip, required this.onTap});

  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 42,
          child: Icon(icon, size: 17, color: Tech.inkDim),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 空对话
// ═══════════════════════════════════════════════════════════════════════════

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.zc});

  final ZcodeAdapter zc;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: zc,
      builder: (context, _) {
        final phase = zc.linkPhase;
        final failed = phase == 'failed';
        final pending = phase != 'ready' && phase != 'failed' && phase != 'idle';
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 140,
                child: MascotMedia(mascot: Mascot.catfox, size: 140),
              ),
              const SizedBox(height: 12),
              const Text('墨狐已就位', style: TextStyle(color: Color(0xFFF2F2F3), fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text('在上方选择会话，或直接发送第一条消息',
                  style: TextStyle(color: Tech.inkDim, fontSize: 12.5)),
              // 引导链未就绪：实时阶段（让「已连接但没会话」一眼看出卡在哪一步）
              if (pending || failed) ...[
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: failed
                              ? Tech.warn.withValues(alpha: 0.45)
                              : Colors.white.withValues(alpha: 0.1),
                          width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (pending) ...[
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                                strokeWidth: 1.6, color: Color(0xFF38BDF8)),
                          ),
                          const SizedBox(width: 10),
                        ] else ...[
                          const Icon(Icons.error_outline_rounded,
                              size: 16, color: Tech.warn),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            _linkPhaseLabel(zc),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: failed ? Tech.warn : Tech.inkDim,
                                fontSize: 12,
                                height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Text('点右上角「链路诊断」查看协议步骤',
                    style: TextStyle(color: Tech.inkFaint, fontSize: 11)),
              ],
            ],
          ),
        );
      },
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// V4 会话视图：行模型直渲（user/assistant/reasoning/toolCall/subagent）
// ═══════════════════════════════════════════════════════════════════════════

class _V4ChatView extends StatefulWidget {
  const _V4ChatView({required this.controller, required this.sessionId, required this.onToast});

  final AppController controller;
  final String sessionId;
  final void Function(String) onToast;

  @override
  State<_V4ChatView> createState() => _V4ChatViewState();
}

class _V4ChatViewState extends State<_V4ChatView> {
  final _scroll = ScrollController();
  final _input = TextEditingController();

  ZcodeAdapter get zc => widget.controller.zcode;

  @override
  void dispose() {
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    });
  }

  Future<void> _send() async {
    final t = _input.text.trim();
    if (t.isEmpty) return;
    _input.clear();
    try {
      await zc.sendMessage(widget.sessionId, t);
      _scrollBottom();
    } catch (e) {
      widget.onToast('发送失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final skin = PlatformSkin.zcode;
    final state = zc.v4StateOf(widget.sessionId);
    final rows = state == null ? const <V4Row>[] : (state.rows.toList()..sort((a, b) => a.rowId.compareTo(b.rowId)));
    final interactions = state?.pendingInteractions ?? const <V4Interaction>[];
    final queue = _queueEntries(state);
    final cfg = zc.sessionConfig(widget.sessionId);
    return Column(
      children: [
        // 模型条（点击切换模型/思考等级）
        InkWell(
          onTap: () => _showModelSheet(context, widget.sessionId, zc, cfg),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            color: Colors.white.withValues(alpha: 0.03),
            child: Row(
              children: [
                const Icon(Icons.memory_rounded, size: 13, color: Tech.inkDim),
                const SizedBox(width: 6),
                Text(
                  '${cfg?['model'] ?? '模型'} · 思考:${cfg?['thought'] ?? '?'}',
                  style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                ),
                const Spacer(),
                if (state?.control?['phase'] != null)
                  Text('phase: ${state!.control?['phase']}',
                      style: TextStyle(
                          color: state.control?['phase'] == 'running'
                              ? const Color(0xFF38BDF8)
                              : Tech.inkFaint,
                          fontSize: 10.5)),
                const Icon(Icons.expand_more_rounded, size: 15, color: Tech.inkFaint),
              ],
            ),
          ),
        ),
        Expanded(
          child: TechScrollFeedback(
            color: skin.accent,
            child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            itemCount: rows.length + interactions.length + 1,
            itemBuilder: (context, i) {
              if (i < rows.length) return _row(context, rows[i]);
              if (i < rows.length + interactions.length) {
                return _interaction(context, interactions[i - rows.length]);
              }
              return const SizedBox(height: 10);
            },
          ),
          ),
        ),
        if (queue.isNotEmpty) _QueueStripZ(queue: queue, zc: zc, sessionId: widget.sessionId),
        _InputBarZ(
          controller: _input,
          onSend: _send,
          onQueue: () async {
            final t = _input.text.trim();
            if (t.isEmpty) return;
            _input.clear();
            await zc.queueMessage(widget.sessionId, t);
            widget.onToast('已加入队列（桌面端空闲时自动发送）');
          },
          onInterrupt: () => zc.interrupt(widget.sessionId),
          running: state?.control?['phase'] == 'running',
        ),
      ],
    );
  }

  List<Map<String, dynamic>> _queueEntries(ZcodeV4SessionState? state) {
    final q = state?.queue;
    final items = q?['items'];
    return items is List ? items.whereType<Map<String, dynamic>>().toList() : const [];
  }

  Widget _row(BuildContext context, V4Row r) {
    const skin = PlatformSkin.zcode;
    if (!r.visible) return const SizedBox.shrink();
    switch (r.kind) {
      case V4RowKind.userInput:
        return _InkBubble(text: r.inputText?.isNotEmpty == true ? r.inputText! : r.text);
      case V4RowKind.assistantText:
        return _WhiteBubble(text: r.text, streaming: r.state == 'streaming');
      case V4RowKind.reasoning:
        return _InkFold(text: r.text, accent: skin.accent, label: '思考');
      case V4RowKind.toolCall:
        return _ToolRowZ(r: r, accent: skin.accent);
      case V4RowKind.subagent:
        return _SubagentRow(r: r, accent: skin.accent);
      case V4RowKind.turnHeader:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Container(width: 18, height: 1, color: Colors.white.withValues(alpha: 0.18)),
              const SizedBox(width: 8),
              Text(_turnLabel(r.state), style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
              const SizedBox(width: 8),
              Expanded(child: Container(height: 1, color: Colors.white.withValues(alpha: 0.08))),
            ],
          ),
        );
      case V4RowKind.artifact:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.description_outlined, size: 13, color: Tech.inkDim),
              const SizedBox(width: 6),
              Flexible(
                child: Text(r.summaryText ?? r.text,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
              ),
            ],
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  String _turnLabel(String state) => switch (state) {
        'running' => '── 进行中',
        'completedSuccess' => '── 完成',
        'completedInterrupted' => '── 已打断',
        'failed' => '── 失败',
        _ => '──',
      };

  Widget _interaction(BuildContext context, V4Interaction i) {
    const skin = PlatformSkin.zcode;
    return switch (i.kind) {
      V4InteractionKind.permission => _InkApproval(
          title: '调用 ${i.toolName ?? '工具'}',
          body: i.summary ?? '',
          options: i.options,
          onPick: (optionId) async {
            await zc.respondApproval(i.interactionId, ApprovalOption(
                optionId: optionId, label: '', kind: optionId == 'decline' ? ApprovalKind.deny : ApprovalKind.allowOnce));
          },
        ),
      V4InteractionKind.userInput => i.freeText
          ? _InkQuestion(prompt: i.prompt ?? '请输入', accent: skin.accent,
              onAnswer: (t) => zc.answerQuestion(i.interactionId, t))
          : _InkApproval(
              title: i.prompt ?? '请选择',
              body: '',
              options: i.options,
              onPick: (optionId) async {
                await zc.respondApproval(i.interactionId, ApprovalOption(
                    optionId: optionId, label: '', kind: ApprovalKind.custom));
              },
            ),
      _ => const SizedBox.shrink(),
    };
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ZCode 行组件（墨白语言：用户=白底墨字，助手=墨底白字）
// ═══════════════════════════════════════════════════════════════════════════

class _InkBubble extends StatelessWidget {
  const _InkBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    // 复测 #4：流动边框（墨黑白皮肤 → 白墨流光）
    return Align(
      alignment: Alignment.centerRight,
      child: TechFlowBorder(
        color: const Color(0xFFF2F2F3),
        radius: 15,
        intensity: 0.7,
        child: Container(
        margin: const EdgeInsets.only(left: 40, top: 4, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        decoration: BoxDecoration(
          color: const Color(0xFFF2F2F3),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(15), topRight: Radius.circular(15),
            bottomLeft: Radius.circular(15), bottomRight: Radius.circular(3),
          ),
        ),
        child: SelectableText(text,
            style: const TextStyle(color: Color(0xFF0A0A0B), fontSize: 14, height: 1.45)),
        ),
      ),
    );
  }
}

class _WhiteBubble extends StatelessWidget {
  const _WhiteBubble({required this.text, required this.streaming});

  final String text;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    // 复测 #4：助手行也收进框体 + 流动边框
    return Align(
      alignment: Alignment.centerLeft,
      child: TechFlowBorder(
        color: Tech.inkDim,
        radius: 14,
        intensity: 0.5,
        child: Container(
        margin: const EdgeInsets.only(right: 30, top: 3, bottom: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.9),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(text,
                style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 14, height: 1.55)),
            if (streaming)
              Container(
                margin: const EdgeInsets.only(top: 3),
                width: 7,
                height: 7,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF38BDF8)),
              ),
          ],
        ),
        ),
      ),
    );
  }
}

/// 墨折（思考/长过程收起）。
class _InkFold extends StatefulWidget {
  const _InkFold({required this.text, required this.accent, required this.label});

  final String text;
  final Color accent;
  final String label;

  @override
  State<_InkFold> createState() => _InkFoldState();
}

class _InkFoldState extends State<_InkFold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: widget.accent.withValues(alpha: 0.4), width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.label,
                      style: TextStyle(color: widget.accent, fontSize: 10.5, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 6),
                  Icon(_open ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
                      size: 12, color: Tech.inkFaint),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: SelectableText(widget.text,
                  style: const TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.5)),
            ),
        ],
      ),
    );
  }
}

class _ToolRowZ extends StatefulWidget {
  const _ToolRowZ({required this.r, required this.accent});

  final V4Row r;
  final Color accent;

  @override
  State<_ToolRowZ> createState() => _ToolRowZState();
}

class _ToolRowZState extends State<_ToolRowZ> {
  bool _open = false;

  String get _stateLabel => switch (widget.r.state) {
        'inputStreaming' || 'pendingApproval' => '待批',
        'running' => '执行中',
        'success' => '完成',
        'error' => '失败',
        'cancelled' => '取消',
        _ => widget.r.state,
      };

  Color get _stateColor => switch (widget.r.state) {
        'success' => Tech.ok,
        'error' => Tech.bad,
        'inputStreaming' || 'pendingApproval' => Tech.warn,
        _ => const Color(0xFF38BDF8),
      };

  @override
  Widget build(BuildContext context) {
    final sc = _stateColor;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.7),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Icon(Icons.terminal_rounded, size: 13, color: sc),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(widget.r.toolName ?? 'tool',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                  Text(_stateLabel, style: TextStyle(color: sc, fontSize: 10, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 4),
                  Icon(_open ? Icons.expand_less : Icons.expand_more, size: 14, color: Tech.inkDim),
                ],
              ),
            ),
          ),
          if (_open) ...[
            if ((widget.r.inputText ?? '').isNotEmpty)
              _kv('输入', widget.r.inputText!),
            if ((widget.r.outputText ?? '').isNotEmpty)
              _kv('输出', widget.r.outputText!),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: TextStyle(color: widget.accent, fontSize: 10)),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.all(7),
              constraints: const BoxConstraints(maxHeight: 180),
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(7),
              ),
              child: SingleChildScrollView(
                child: SelectableText(v,
                    style: const TextStyle(color: Tech.inkDim, fontSize: 10.5, fontFamily: 'monospace')),
              ),
            ),
          ],
        ),
      );
}

class _SubagentRow extends StatelessWidget {
  const _SubagentRow({required this.r, required this.accent});

  final V4Row r;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 14),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.account_tree_outlined, size: 13, color: accent),
          const SizedBox(width: 7),
          Flexible(
            child: Text('子智能体 · ${r.summaryText ?? r.toolName ?? r.childSessionId ?? ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
          ),
        ],
      ),
    );
  }
}

class _InkApproval extends StatelessWidget {
  const _InkApproval({
    required this.title,
    required this.body,
    required this.options,
    required this.onPick,
  });

  final String title;
  final String body;
  final List<({String optionId, String label})> options;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final opts = options.isNotEmpty
        ? options
        : const [
            (optionId: 'accept', label: '允许'),
            (optionId: 'decline', label: '拒绝'),
          ];
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: Colors.white.withValues(alpha: 0.06),
        border: Border.all(color: Colors.white.withValues(alpha: 0.3), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_rounded, size: 15, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(child: Text(title,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700))),
            ],
          ),
          if (body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 23),
              child: Text(body, maxLines: 4, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.4)),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in opts)
                BouncyPress(
                  scale: 0.94,
                  onTap: () => onPick(o.optionId),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: o.optionId == 'decline'
                          ? Colors.white.withValues(alpha: 0.06)
                          : const Color(0xFFF2F2F3),
                      border: o.optionId == 'decline'
                          ? Border.all(color: Colors.white.withValues(alpha: 0.4), width: 1)
                          : null,
                    ),
                    child: Text(o.label.isEmpty ? o.optionId : o.label,
                        style: TextStyle(
                            color: o.optionId == 'decline' ? Tech.inkDim : const Color(0xFF0A0A0B),
                            fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InkQuestion extends StatefulWidget {
  const _InkQuestion({required this.prompt, required this.accent, required this.onAnswer});

  final String prompt;
  final Color accent;
  final Future<void> Function(String) onAnswer;

  @override
  State<_InkQuestion> createState() => _InkQuestionState();
}

class _InkQuestionState extends State<_InkQuestion> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: widget.accent.withValues(alpha: 0.08),
        border: Border.all(color: widget.accent.withValues(alpha: 0.5), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.prompt, style: const TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  autofocus: true,
                  style: const TextStyle(color: Tech.ink, fontSize: 13.5),
                  decoration: const InputDecoration(
                    hintText: '输入回答…',
                    isDense: true,
                    filled: true,
                    fillColor: Color(0x14FFFFFF),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              BouncyPress(
                scale: 0.9,
                onTap: () {
                  final t = _ctrl.text.trim();
                  if (t.isNotEmpty) widget.onAnswer(t);
                },
                child: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFF2F2F3)),
                  child: const Icon(Icons.arrow_upward_rounded, color: Color(0xFF0A0A0B), size: 19),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 队列条 + 输入栏
// ═══════════════════════════════════════════════════════════════════════════

class _QueueStripZ extends StatelessWidget {
  const _QueueStripZ({required this.queue, required this.zc, required this.sessionId});

  final List<Map<String, dynamic>> queue;
  final ZcodeAdapter zc;
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 110),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x1AFFFFFF), width: 0.6)),
      ),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        itemCount: queue.length,
        itemBuilder: (context, i) {
          final e = queue[i];
          final id = e['queueItemId']?.toString() ?? e['id']?.toString() ?? '';
          final text = e['inputText']?.toString() ?? e['text']?.toString() ?? '';
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                const Icon(Icons.low_priority_rounded, size: 13, color: Tech.inkDim),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(text.isEmpty ? '(队列项)' : text,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
                ),
                Tooltip(
                  message: '立即发送',
                  child: InkWell(
                    onTap: () => zc.sendQueuedNow(sessionId, id),
                    child: const Icon(Icons.bolt_rounded, size: 15, color: Color(0xFF38BDF8)),
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: '移出队列',
                  child: InkWell(
                    onTap: () => zc.deleteQueueItem(sessionId, id),
                    child: const Icon(Icons.delete_outline_rounded, size: 15, color: Tech.inkDim),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _InputBarZ extends StatelessWidget {
  const _InputBarZ({
    required this.controller,
    required this.onSend,
    required this.onQueue,
    required this.onInterrupt,
    required this.running,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final VoidCallback onQueue;
  final VoidCallback onInterrupt;
  final bool running;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.8),
                  color: Colors.white.withValues(alpha: 0.045),
                ),
                child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 5,
                  style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 14),
                  decoration: const InputDecoration(
                    hintText: '对墨狐说…',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // 排队（不占用当前运行）
            Tooltip(
              message: '加入队列',
              child: BouncyPress(
                scale: 0.9,
                onTap: onQueue,
                child: Container(
                  width: 40,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    color: Colors.white.withValues(alpha: 0.05),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.13), width: 0.7),
                  ),
                  child: const Icon(Icons.playlist_add_rounded, size: 18, color: Tech.inkDim),
                ),
              ),
            ),
            const SizedBox(width: 8),
            running
                ? Tooltip(
                    message: '打断',
                    child: BouncyPress(
                      scale: 0.9,
                      onTap: onInterrupt,
                      child: Container(
                        width: 44,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Tech.bad.withValues(alpha: 0.7), width: 1),
                          color: Tech.bad.withValues(alpha: 0.14),
                        ),
                        child: const Icon(Icons.stop_rounded, color: Tech.bad, size: 22),
                      ),
                    ),
                  )
                : BouncyPress(
                    scale: 0.9,
                    onTap: onSend,
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFF2F2F3)),
                      child: const Icon(Icons.arrow_upward_rounded, color: Color(0xFF0A0A0B), size: 22),
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 模型/思考等级 sheet（switchModelConfig 三字段必填，docs/phase0/08 §11/§20）
// ═══════════════════════════════════════════════════════════════════════════

Future<void> _showModelSheet(
  BuildContext context,
  String sessionId,
  ZcodeAdapter zc,
  Map<String, dynamic>? cfg,
) async {
  final thoughtLevels = (cfg?['thoughtLevels'] as List?)?.map((e) => e.toString()).toList()
      ?? ['off', 'low', 'high'];
  String model = cfg?['model']?.toString() ?? '';
  String thought = cfg?['thought']?.toString() ?? thoughtLevels.first;
  String provider = cfg?['provider']?.toString() ?? '';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('模型 / 思考等级'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: TextEditingController(text: model),
              decoration: const InputDecoration(labelText: 'model（如 glm-5.3）'),
              onChanged: (v) => model = v.trim(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: TextEditingController(text: provider),
              decoration: const InputDecoration(labelText: 'provider（可选）'),
              onChanged: (v) => provider = v.trim(),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              children: [
                for (final t in thoughtLevels)
                  ChoiceChip(
                    label: Text(t),
                    selected: thought == t,
                    onSelected: (_) => setState(() => thought = t),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('切换')),
        ],
      ),
    ),
  );
  if (ok != true || model.isEmpty) return;
  try {
    await zc.switchModel(sessionId, model: model, thought: thought);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已切换：$model · $thought'), behavior: SnackBarBehavior.floating));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('切换失败：$e'), behavior: SnackBarBehavior.floating));
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 设备 / 子智能体 / 链路诊断 sheets
// ═══════════════════════════════════════════════════════════════════════════

/// 协议步骤诊断：relay → bootstrap → bridge → handshake → tasks →
/// sessions-index 每步的状态，加最近日志（可复制）。
Future<void> _showLinkDiagnostics(BuildContext context, ZcodeAdapter zc) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => AnimatedBuilder(
      animation: zc,
      builder: (ctx, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                const Expanded(
                  child: Text('ZCode 远控链路诊断',
                      style: TextStyle(
                          color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                TextButton(
                  onPressed: () {
                    final text = StringBuffer()
                      ..writeln('phase: ${zc.linkPhase} ${zc.linkPhaseDetail ?? ''}')
                      ..writeln('relay: ${zc.relayStateName}')
                      ..writeln('sessionRows: ${zc.sessionRowCount}')
                      ..writeln('--- steps ---');
                    for (final s in zc.linkSteps) {
                      text.writeln('${s.at.toIso8601String()} [${s.name}] ${s.state.name} ${s.detail}');
                    }
                    text.writeln('--- log ---');
                    text.writeln(zc.debugLog().join('\n'));
                    Clipboard.setData(ClipboardData(text: text.toString()));
                    ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('诊断信息已复制')));
                  },
                  child: const Text('复制', style: TextStyle(fontSize: 12.5)),
                ),
              ]),
              const SizedBox(height: 4),
              Text(
                '阶段：${zc.linkPhase}  ·  relay：${zc.relayStateName}  ·  会话：${zc.sessionRowCount}',
                style: const TextStyle(color: Tech.inkDim, fontSize: 12),
              ),
              if (zc.linkPhaseDetail != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(zc.linkPhaseDetail!,
                      style: const TextStyle(color: Tech.warn, fontSize: 12)),
                ),
              const SizedBox(height: 10),
              const Text('协议步骤',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 11.5)),
              const SizedBox(height: 4),
              if (zc.linkSteps.isEmpty)
                const Text('（尚无步骤：进入 paired 后开始引导）',
                    style: TextStyle(color: Tech.inkFaint, fontSize: 12))
              else
                for (final s in zc.linkSteps.reversed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2.5),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(
                        switch (s.state) {
                          ZcodeLinkState.ok => Icons.check_circle_outline_rounded,
                          ZcodeLinkState.failed => Icons.cancel_outlined,
                          ZcodeLinkState.pending => Icons.timelapse_rounded,
                        },
                        size: 14,
                        color: switch (s.state) {
                          ZcodeLinkState.ok => Tech.ok,
                          ZcodeLinkState.failed => Tech.bad,
                          ZcodeLinkState.pending => const Color(0xFF38BDF8),
                        },
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 92,
                        child: Text('${s.name}\n${_hms(s.at)}',
                            style: const TextStyle(
                                color: Tech.inkDim, fontSize: 11, height: 1.3)),
                      ),
                      Expanded(
                        child: Text(s.detail,
                            style: const TextStyle(
                                color: Tech.ink, fontSize: 11.5, height: 1.3)),
                      ),
                    ]),
                  ),
              const SizedBox(height: 10),
              const Text('最近日志',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 11.5)),
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectionArea(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final line in zc.debugLog().reversed.take(80).toList().reversed)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1),
                            child: Text(line,
                                style: const TextStyle(
                                    color: Tech.inkDim,
                                    fontSize: 10,
                                    fontFamily: 'monospace',
                                    height: 1.3)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String _hms(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

Future<void> _showDevices(BuildContext context, AppController controller) {
  final zc = controller.zcode;
  return showModalBottomSheet(
    context: context,
    builder: (ctx) => AnimatedBuilder(
      animation: controller,
      builder: (ctx, _) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Text('设备（多端配对管理）',
                style: TextStyle(color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final d in controller.devices)
              ListTile(
                leading: Icon(
                  Icons.devices_rounded,
                  color: d.id == zc.activeDeviceId ? const Color(0xFF38BDF8) : Tech.inkDim,
                  size: 20,
                ),
                title: Text(d.label, style: const TextStyle(color: Tech.ink, fontSize: 13.5)),
                subtitle: d.id == zc.activeDeviceId
                    ? const Text('当前连接', style: TextStyle(color: Tech.inkFaint, fontSize: 11))
                    : null,
                trailing: PopupMenuButton<String>(
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'switch', child: Text('切换到此设备')),
                    PopupMenuItem(value: 'forget', child: Text('忘记此设备')),
                  ],
                  onSelected: (v) async {
                    if (v == 'switch') await zc.switchDevice(d.id);
                    if (v == 'forget') await zc.forgetDevice(d.id);
                  },
                ),
              ),
            if (controller.devices.isEmpty)
              const Text('暂无保存的设备（配对后自动保存，凭据加密）',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 12)),
          ],
        ),
      ),
    ),
  );
}

void _showSubagents(BuildContext context, String? active, ZcodeAdapter zc) {
  final state = active == null ? null : zc.v4StateOf(active);
  final subs = state?.subagents;
  showModalBottomSheet(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          const Text('子智能体',
              style: TextStyle(color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (subs == null || subs.isEmpty)
            const Text('（本会话暂无子智能体）', style: TextStyle(color: Tech.inkFaint, fontSize: 12.5))
          else
            Text(const JsonEncoder.withIndent('  ').convert(subs),
                style: const TextStyle(color: Tech.inkDim, fontSize: 11, fontFamily: 'monospace')),
        ],
      ),
    ),
  );
}
