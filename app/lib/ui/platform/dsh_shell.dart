import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:share_plus/share_plus.dart';
import '../voice_input.dart';

import '../../adapters/dsh_adapter.dart';
import '../../dsh/dsh_store.dart';
import '../../design/effects.dart';
import '../../design/flow_border.dart';
import '../../design/tech_background.dart';
import '../../design/tech_theme.dart';
import '../../state/app_controller.dart';
import '../mascot_media.dart';
import '../toast.dart';
import '../mascots.dart';
import '../portal_button.dart';

/// DSH 平台 Shell —— 「蓝色大肥鱼」DeepSeek 娘的宝蓝领域。
///
/// 视觉：深海宝蓝渐变 + 鲸鳍耳女仆吉祥物 + 电蓝霓虹；独立于其他平台的
/// 交互骨架（侧边栏只放对话，返航走 [PortalButton]）。
/// 功能对齐 dsh-go（docs/phase0/10）：会话管理 / 流式 / 工具卡 / 过程折叠 /
/// 插话与打断 / 审批 / 问答 / 队列 / 模型与权限预设 / 上传 / 语音 /
/// 插件管理 / 分享卡 / 后台任务 / 上下文油表。
class DshShell extends StatefulWidget {
  const DshShell({super.key, required this.controller, this.initialSession});

  final AppController controller;

  /// 统一搜索深链：连接建立后自动打开的会话 id。
  final String? initialSession;

  @override
  State<DshShell> createState() => _DshShellState();
}

class _DshShellState extends State<DshShell> {
  late final DshStore store = DshStore(widget.controller.dsh);
  final _scaffold = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    store.attach();
    if (widget.initialSession != null) store.pendingOpen = widget.initialSession;
  }

  @override
  void dispose() {
    store.dispose();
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
    final skin = PlatformSkin.dsh;
    return TechBackground(
      skin: skin,
      // 复测 #3：数据流细节层（8 主列 + 6 远景细列）提强度 0.5→0.62。
      intensity: 0.62,
      child: Scaffold(
        key: _scaffold,
        backgroundColor: Colors.transparent,
        appBar: _chrome(context, skin),
        endDrawer: _DshDebugDrawer(store: store),
        drawerEnableOpenDragGesture: false,
        body: TechFlowClock(
        child: AnimatedBuilder(
          animation: store,
          builder: (context, _) {
            // store.notice → SnackBar（统一错误/成功出口）
            if (store.notice != null) {
              final n = store.notice!;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _toast(n);
                store.clearNotice();
              });
            }
            if (!store.connected) return _ConnectCard(store: store, skin: skin);
            return Stack(
              children: [
                store.active == null
                    ? _Welcome(skin: skin, onNewChat: () => store.createSession())
                    : _ChatView(store: store),
                // 全局审批浮层（会话之外也可决策）
                for (final a in store.approvals)
                  Align(
                    alignment: Alignment.topCenter,
                    child: DshApprovalBanner(
                      approval: a,
                      skin: skin,
                      onDecide: (allow) => store.decideApproval(a, allow: allow),
                    ),
                  ),
              ],
            );
          },
        ),
        ),
        drawer: _DshSidebar(store: store, onToast: _toast),
      ),
    );
  }

  PreferredSizeWidget _chrome(BuildContext context, PlatformSkin skin) {
    return PreferredSize(
      preferredSize: const Size.fromHeight(56),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xCC051631), Color(0x88051631)],
          ),
          border: Border(bottom: BorderSide(color: Color(0x265B9DFF), width: 0.7)),
        ),
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 52,
            child: AnimatedBuilder(
              animation: store,
              builder: (context, _) => Row(
                children: [
                  const SizedBox(width: 6),
                  Builder(
                    builder: (ctx) => BouncyPress(
                      scale: 0.9,
                      onTap: () => Scaffold.of(ctx).openDrawer(),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Icon(Icons.menu_rounded, color: skin.accent, size: 22),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  // 平台吉祥物头像（DSH 娘特写）
                  BouncyPress(
                    scale: 0.92,
                    onTap: () => Scaffold.of(context).openEndDrawer(),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0x142196F3),
                        border: Border.all(color: skin.primary.withValues(alpha: 0.6), width: 1),
                      ),
                      child: MascotMedia(mascot: Mascot.whale, size: 34, headOnly: true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('DSH', style: glowText(skin.glow, size: 17, weight: FontWeight.w800)),
                        Text(
                          store.connected
                              ? (store.currentModel ?? '已连接 · 蓝色大肥鱼值守')
                              : '未连接 · 点击侧栏配置',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  if (store.activeRunning) _RunningOrb(color: skin.accent),
                  PortalButton(color: skin.accent),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 连接卡：只需接入地址（P0-3：纯 URL，无 token）
// ═══════════════════════════════════════════════════════════════════════════

class _ConnectCard extends StatefulWidget {
  const _ConnectCard({required this.store, required this.skin});

  final DshStore store;
  final PlatformSkin skin;

  @override
  State<_ConnectCard> createState() => _ConnectCardState();
}

class _ConnectCardState extends State<_ConnectCard> {
  final _ctrl = TextEditingController(text: DshAdapter.defaultEndpoint);
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final addr = _ctrl.text.trim();
    if (addr.isEmpty || _busy) return;
    setState(() => _busy = true);
    await widget.store.connect(addr);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: GlassPanel(
          padding: const EdgeInsets.all(24),
          tint: skin.primary,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 118,
                height: 118,
                child: MascotMedia(mascot: Mascot.whale, size: 118, circle: false),
              ),
              const SizedBox(height: 8),
              Center(child: Text('DSH · 蓝色大肥鱼', style: glowText(skin.glow, size: 20))),
              const SizedBox(height: 6),
              const Center(
                child: Text(
                  '只需接入地址（网关自动完成鉴权，无需 token）\n例：http://100.102.28.66:3081',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Tech.inkDim, fontSize: 12.5, height: 1.5),
                ),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _ctrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.lan_outlined, size: 20),
                  hintText: 'http://主机:3081',
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.06),
                ),
                onSubmitted: (_) => _go(),
              ),
              const SizedBox(height: 14),
              GlowButton(
                label: _busy ? '正在汇入深流…' : '连接',
                icon: Icons.anchor_rounded,
                color: skin.primary,
                expand: true,
                busy: _busy,
                onPressed: _go,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 欢迎页（未开任何对话）
// ═══════════════════════════════════════════════════════════════════════════

class _Welcome extends StatelessWidget {
  const _Welcome({required this.skin, required this.onNewChat});

  final PlatformSkin skin;
  final VoidCallback onNewChat;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 复测 #1：Shell 中央吉祥物统一 136（AG/ZCode 同规格）
          SizedBox.square(
            dimension: 136,
            child: MascotMedia(mascot: Mascot.whale, size: 136, circle: false),
          ),
          const SizedBox(height: 14),
          Text('深海已就绪', style: glowText(skin.glow, size: 19)),
          const SizedBox(height: 6),
          const Text('打开左侧抽屉选择对话，或新建一段航程',
              style: TextStyle(color: Tech.inkDim, fontSize: 12.5)),
          const SizedBox(height: 18),
          GlowButton(label: '新建对话', icon: Icons.add_rounded, color: skin.primary, onPressed: onNewChat),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 对话视图：转录 + 流式 + 工具卡 + 折叠 + 队列/问答/任务
// ═══════════════════════════════════════════════════════════════════════════

class _ChatView extends StatefulWidget {
  const _ChatView({required this.store});

  final DshStore store;

  @override
  State<_ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<_ChatView> {
  final _scroll = ScrollController();
  final _input = TextEditingController();
  bool _atBottom = true;
  bool _steer = false; // 插话模式：下一条消息插到当前步骤
  final List<Map<String, dynamic>> _pendingFiles = []; // 上传回执（file 块）

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  void _onScroll() {
    final atBottom = _scroll.position.pixels >= _scroll.position.maxScrollExtent - 60;
    if (atBottom != _atBottom) setState(() => _atBottom = atBottom);
    // 顶部分页（向前翻页）
    if (_scroll.position.pixels <= 4 &&
        widget.store.hasMore &&
        !widget.store.loadingMore) {
      widget.store.loadMore();
    }
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty && _pendingFiles.isEmpty) return;
    final content = <Map<String, dynamic>>[
      for (final f in _pendingFiles) {'type': 'file', 'receiptId': f['receiptId']},
      if (text.isNotEmpty) {'type': 'text', 'text': text},
    ];
    _input.clear();
    setState(() => _pendingFiles.clear());
    await widget.store.prompt(content, steer: _steer);
    _scrollBottom();
  }

  // ═══ #18 项 5：编辑后重发 / 重新回答（协议层 = session/fork before-prompt） ═══

  DshStore get store => widget.store;

  void _userMessageMenu(DshUserMessage m) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_rounded, size: 18),
              title: const Text('复制', style: TextStyle(fontSize: 13.5)),
              onTap: () async {
                Navigator.pop(ctx);
                await Clipboard.setData(ClipboardData(text: m.text));
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_rounded, size: 18),
              title: const Text('编辑后重发（原对话保留）',
                  style: TextStyle(fontSize: 13.5)),
              onTap: () {
                Navigator.pop(ctx);
                _editResend(m);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _assistantMessageMenu(DshAssistantMessage m) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_rounded, size: 18),
              title: const Text('复制', style: TextStyle(fontSize: 13.5)),
              onTap: () async {
                Navigator.pop(ctx);
                await Clipboard.setData(ClipboardData(text: m.text));
              },
            ),
            ListTile(
              leading: const Icon(Icons.refresh_rounded, size: 18),
              title: const Text('重新回答（在新分叉中重跑提问）',
                  style: TextStyle(fontSize: 13.5)),
              onTap: () {
                Navigator.pop(ctx);
                _regenerate(m);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// 编辑后重发：分叉到这条消息之前 → 原文回填输入框（用户改完自己发送）。
  Future<void> _editResend(DshUserMessage m) async {
    final sid = store.active;
    if (sid == null) return;
    try {
      await store.forkBeforeUserMessage(sid, m.seq);
      if (!mounted) return;
      setState(() {
        _input.text = m.text;
        _input.selection = TextSelection.collapsed(offset: m.text.length);
      });
      SkToast.show(context, platform: 'DSH', message: '已填入输入框——修改后发送即重新开始这一轮', error: false);
    } catch (e) {
      SkToast.show(context, platform: 'DSH', message: '编辑重发失败：$e');
    }
  }

  /// 重新回答：找到该回复前最近一条用户提问 → 分叉 → 原文重发。
  /// dsh-go 同款约束：回合进行中不可用（live 非空 = 正在流式）。
  Future<void> _regenerate(DshAssistantMessage m) async {
    final sid = store.active;
    if (sid == null) return;
    if (store.live != null) {
      SkToast.show(context, platform: 'DSH', message: '当前回合仍在生成——先停止再重新回答');
      return;
    }
    final items = store.transcript.items;
    final i = items.indexOf(m);
    DshUserMessage? prompt;
    for (var k = i - 1; k >= 0; k--) {
      if (items[k] is DshUserMessage) {
        prompt = items[k] as DshUserMessage;
        break;
      }
    }
    if (prompt == null || prompt.text.trim().isEmpty) {
      SkToast.show(context, platform: 'DSH', message: '找不到这条回复对应的提问');
      return;
    }
    if (prompt.attachments.isNotEmpty) {
      SkToast.show(context, platform: 'DSH', message: '带附件的提问暂不支持重新回答（附件需重新上传）');
      return;
    }
    try {
      await store.forkBeforeUserMessage(sid, prompt.seq);
      await store.prompt([
        {'type': 'text', 'text': prompt.text},
      ]);
      SkToast.show(context, platform: 'DSH', message: '正在重新回答（原对话保留）', error: false);
    } catch (e) {
      SkToast.show(context, platform: 'DSH', message: '重新回答失败：$e');
    }
  }

  Future<void> _upload() async {
    const typeGroup = XTypeGroup(label: '文件'); // ignore: 非常量构造亦可
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;
    try {
      final bytes = await file.readAsBytes();
      final receipt = await widget.store.uploadFile(file.name, bytes);
      if (receipt != null && mounted) {
        setState(() => _pendingFiles.add(receipt));
      }
    } catch (e) {
      widget.store.run(() async => throw Exception('读取文件失败：$e'), fail: '上传失败');
    }
  }

  /// 复测 #16：并入共享 SkVoice（此前自带一份 STT 初始化，同样吃
  /// recognizer_not_available；且「点停止」也要先过一遍 initialize）。
  /// 失败分类提示收敛进 SkVoice（权限类点按直达系统设置）。
  Future<void> _voice() async {
    await SkVoice.toggle(context, target: _input, platform: 'DSH');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final skin = PlatformSkin.dsh;
    return Column(
      children: [
        _MetaStrip(store: store, skin: skin),
        Expanded(
          // 复测 #9：点开的会话框体视觉优化 —— 圆角玻璃面板收拢转录区
          child: Container(
            margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
              color: Colors.white.withValues(alpha: 0.03),
              border: Border.all(color: const Color(0x265B9DFF), width: 0.7),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
              TechScrollFeedback(
                color: skin.accent,
                child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                itemCount: store.transcript.visible.length + (store.live != null ? 1 : 0) + 1,
                itemBuilder: (context, i) {
                  final visible = store.transcript.visible.toList();
                  if (i < visible.length) return _item(context, visible[i]);
                  if (i == visible.length && store.live != null) {
                    return _LiveBubble(live: store.live!, skin: skin);
                  }
                  return const SizedBox(height: 12);
                },
              ),
              ),
              if (store.loadingMore)
                const Positioned(
                  top: 6,
                  left: 0,
                  right: 0,
                  child: Center(child: _TinySpinner()),
                ),
              if (!_atBottom)
                Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8, bottom: 8),
                    child: BouncyPress(
                      scale: 0.9,
                      onTap: _scrollBottom,
                      child: CircleAvatar(
                        radius: 17,
                        backgroundColor: Colors.black.withValues(alpha: 0.45),
                        child: Icon(Icons.arrow_downward_rounded, size: 18, color: skin.accent),
                      ),
                    ),
                  ),
                ),
            ],
            ),
          ),
        ),
        _ScheduleCard(store: store, skin: skin),
        _QueueStrip(store: store, skin: skin),
        _QuestionsCard(store: store, skin: skin),
        _JobsStrip(store: store, skin: skin),
        _InputBar(
          store: store,
          skin: skin,
          controller: _input,
          steer: _steer,
          hasFiles: _pendingFiles.isNotEmpty,
          listening: SkVoice.isListening,
          onSteerToggle: () => setState(() => _steer = !_steer),
          onSend: _send,
          onUpload: _upload,
          onVoice: _voice,
          onInterrupt: () => store.cancel(),
          onModel: () => _showModelSheet(context, store),
        ),
      ],
    );
  }

  Widget _item(BuildContext context, DshItem item) {
    final skin = PlatformSkin.dsh;
    switch (item) {
      case DshUserMessage m:
        return _UserBubble(
          text: m.text,
          attachments: m.attachments,
          source: m.source,
          color: skin.primary,
          // #18 项 5：长按 → 复制 / 编辑后重发（fork-before-prompt）
          onLongPress: () => _userMessageMenu(m),
        );
      case DshAssistantMessage m:
        return GestureDetector(
          // #18 项 5：长按 → 复制 / 重新回答（fork 到提问前重发）
          onLongPress: () => _assistantMessageMenu(m),
          child: _AssistantBubble(
            text: m.text,
            reasoning: m.reasoning,
            model: m.model ?? m.provider,
            usage: m.usage,
            messageId: m.messageId,
            store: widget.store,
            skin: skin,
          ),
        );
      case DshToolActivity t:
        return _ToolCard(t: t, accent: skin.accent);
      case DshJobNote j:
        return _JobNote(j: j, accent: skin.accent);
      case DshTriggerNote t:
        return _TriggerCard(t: t, accent: skin.accent);
      case DshMarker mk when mk.kind == DshMarkerKind.compaction:
        return _CompactionBar(label: mk.label, detail: mk.detail, accent: skin.accent);
      default:
        return const SizedBox.shrink();
    }
  }
}

/// 复测 #7：定时任务等唤醒消息 —— 默认收起的触发卡（对齐 web
/// TurnTriggerNodeView：标题=触发类型 + 时间，点击展开看提示词原文）。
class _TriggerCard extends StatefulWidget {
  const _TriggerCard({required this.t, required this.accent});

  final DshTriggerNote t;
  final Color accent;

  @override
  State<_TriggerCard> createState() => _TriggerCardState();
}

class _TriggerCardState extends State<_TriggerCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    String hh = '';
    if (t.time != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(t.time!);
      hh = ' · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(right: 34, top: 4, bottom: 4),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.88),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: widget.accent.withValues(alpha: 0.08),
          border: Border.all(color: widget.accent.withValues(alpha: 0.4), width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Icon(Icons.bolt_rounded, size: 14, color: widget.accent),
                    const SizedBox(width: 8),
                    Text(t.label,
                        style: TextStyle(
                            color: widget.accent,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(width: 6),
                    Text(hh, style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                    const Spacer(),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(Icons.expand_more_rounded,
                          size: 16, color: Tech.inkDim),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedCrossFade(
              duration: const Duration(milliseconds: 200),
              crossFadeState: _open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
              firstChild: const SizedBox(width: double.infinity),
              secondChild: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: SelectableText(
                  t.text,
                  style: const TextStyle(color: Tech.inkDim, fontSize: 12.5, height: 1.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 转录组件
// ═══════════════════════════════════════════════════════════════════════════

class _TinySpinner extends StatelessWidget {
  const _TinySpinner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Colors.black.withValues(alpha: 0.4),
      ),
      child: const Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6)),
        SizedBox(width: 8),
        Text('上翻读取更早的记录…', style: TextStyle(color: Tech.inkDim, fontSize: 11.5)),
      ]),
    );
  }
}

class _RunningOrb extends StatelessWidget {
  const _RunningOrb({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 1300),
      onEnd: () {},
      builder: (context, v, _) {
        // 用呼吸透明度模拟「运行中」水滴
        final a = 0.5 + 0.5 * math.sin(v * math.pi * 2);
        return Container(
          width: 10,
          height: 10,
          margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: 0.35 + 0.55 * a),
            boxShadow: [BoxShadow(color: color.withValues(alpha: 0.5 * a), blurRadius: 10)],
          ),
        );
      },
    );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({
    required this.text,
    required this.attachments,
    required this.source,
    required this.color,
    this.onLongPress,
  });

  final String text;
  final List<Map<String, dynamic>> attachments;
  final String? source;
  final Color color;

  /// #18 项 5：长按 → 复制 / 编辑后重发。
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final isSteer = source == 'steer';
    // 复测 #4：流动边框（用户/插话）；#18 项 5：长按 → 复制 / 编辑后重发
    return GestureDetector(
      onLongPress: onLongPress,
      child: Align(
      alignment: Alignment.centerRight,
      child: TechFlowBorder(
        color: color,
        radius: 16,
        intensity: 0.9,
        child: Container(
        margin: const EdgeInsets.only(left: 42, top: 4, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [
            color.withValues(alpha: 0.30),
            color.withValues(alpha: 0.14),
          ]),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(4),
          ),
          border: Border.all(color: color.withValues(alpha: 0.5), width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (isSteer)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('⚡ 插话', style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.w700)),
              ),
            if (text.isNotEmpty)
              SelectableText(text, style: const TextStyle(color: Tech.ink, fontSize: 14.5, height: 1.45)),
            for (final _ in attachments)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Icon(Icons.insert_drive_file_rounded,
                    size: 15, color: color.withValues(alpha: 0.85)),
              ),
          ],
        ),
        ),
      ),
      ),
    );
  }
}

class _AssistantBubble extends StatelessWidget {
  const _AssistantBubble({
    required this.text,
    required this.reasoning,
    required this.model,
    required this.usage,
    required this.messageId,
    required this.store,
    required this.skin,
  });

  final String text;
  final String reasoning;
  final String? model;
  final Map<String, dynamic> usage;
  final String? messageId;
  final DshStore store;
  final PlatformSkin skin;

  void _share() {
    final buf = StringBuffer(text);
    if (reasoning.isNotEmpty) buf..writeln()..writeln('—— 思考 ——')..writeln(reasoning);
    SharePlus.instance.share(ShareParams(text: buf.toString(), title: 'DSH 分享卡'));
  }

  @override
  Widget build(BuildContext context) {
    // 复测 #4：流动边框（助手）
    return Align(
      alignment: Alignment.centerLeft,
      child: TechFlowBorder(
        color: skin.primary,
        radius: 16,
        intensity: 0.55,
        child: Container(
        margin: const EdgeInsets.only(right: 34, top: 4, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.88),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(4),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(16),
          ),
          border: Border.all(color: skin.primary.withValues(alpha: 0.28), width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (reasoning.isNotEmpty) _ReasoningFold(text: reasoning, accent: skin.accent),
            if (text.isNotEmpty)
              MarkdownBody(
                data: text,
                selectable: true,
                // 复测 #5：Markdown 图片（网络图）真渲染
                imageBuilder: (uri, _, __) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220, maxHeight: 220),
                      child: Image.network(
                        uri.toString(),
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Text('[图片加载失败：${uri.host}]',
                            style: const TextStyle(color: Tech.inkFaint, fontSize: 11)),
                      ),
                    ),
                  ),
                ),
                styleSheet: MarkdownStyleSheet(
                  p: const TextStyle(color: Tech.ink, fontSize: 14.5, height: 1.5),
                  h1: const TextStyle(color: Tech.ink, fontSize: 18, fontWeight: FontWeight.w700),
                  h2: const TextStyle(color: Tech.ink, fontSize: 16.5, fontWeight: FontWeight.w700),
                  h3: const TextStyle(color: Tech.ink, fontSize: 15, fontWeight: FontWeight.w600),
                  code: TextStyle(color: skin.accent, fontSize: 12.5,
                      fontFamily: 'monospace', backgroundColor: Color(0x14FFFFFF)),
                  codeblockDecoration: BoxDecoration(
                    color: const Color(0x0A000000),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  blockquote: const TextStyle(color: Tech.inkDim, fontSize: 13.5, fontStyle: FontStyle.italic),
                  listBullet: const TextStyle(color: Tech.ink, fontSize: 14.5),
                ),
              ),
            const SizedBox(height: 4),
            Row(
              children: [
                if (model != null)
                  Text(model!, style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                const Spacer(),
                if (usage.isNotEmpty)
                  Text(
                    _usageLabel(),
                    style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 15,
                  color: Tech.inkFaint,
                  tooltip: '点赞',
                  onPressed: messageId == null
                      ? null
                      : () => store.feedback(messageId!, positive: true),
                  icon: const Icon(Icons.thumb_up_alt_rounded),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 15,
                  color: Tech.inkFaint,
                  tooltip: '点踩',
                  onPressed: messageId == null
                      ? null
                      : () => store.feedback(messageId!, positive: false),
                  icon: const Icon(Icons.thumb_down_alt_rounded),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 15,
                  color: Tech.inkFaint,
                  tooltip: '分享卡',
                  onPressed: _share,
                  icon: const Icon(Icons.ios_share_rounded),
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }

  String _usageLabel() {
    final parts = <String>[];
    final inTok = usage['uncachedInputTokens'] ?? usage['inputTokens'];
    final out = usage['outputTokens'];
    if (inTok is num) parts.add('入${_k(inTok)}');
    if (out is num) parts.add('出${_k(out)}');
    final cacheR = usage['cacheReadTokens'];
    if (cacheR is num && cacheR > 0) parts.add('缓${_k(cacheR)}');
    return parts.join(' · ');
  }

  static String _k(num v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)}k' : '$v';
}

/// 思考过程折叠（默认收起，dsh-go 的过程折叠语义）。
class _ReasoningFold extends StatefulWidget {
  const _ReasoningFold({required this.text, required this.accent});

  final String text;
  final Color accent;

  @override
  State<_ReasoningFold> createState() => _ReasoningFoldState();
}

class _ReasoningFoldState extends State<_ReasoningFold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: widget.accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: widget.accent.withValues(alpha: 0.25), width: 0.7),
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
                  Icon(Icons.psychology_alt_rounded, size: 14, color: widget.accent),
                  const SizedBox(width: 6),
                  Text('思考过程',
                      style: TextStyle(color: widget.accent, fontSize: 11.5, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Icon(_open ? Icons.expand_less : Icons.expand_more, size: 16, color: Tech.inkDim),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: SelectableText(
                widget.text,
                style: const TextStyle(color: Tech.inkDim, fontSize: 12.5, height: 1.5),
              ),
            ),
        ],
      ),
    );
  }
}

/// 工具调用卡（名称 + 参数摘要；展开看参数与结果；错误态红边）。
class _ToolCard extends StatefulWidget {
  const _ToolCard({required this.t, required this.accent});

  final DshToolActivity t;
  final Color accent;

  @override
  State<_ToolCard> createState() => _ToolCardState();
}

class _ToolCardState extends State<_ToolCard> {
  bool _open = false;

  IconData get _icon {
    final n = widget.t.name.toLowerCase();
    if (n.contains('read') || n.contains('file')) return Icons.description_outlined;
    if (n.contains('edit') || n.contains('write')) return Icons.edit_outlined;
    if (n.contains('terminal') || n.contains('bash') || n.contains('shell')) {
      return Icons.terminal_rounded;
    }
    if (n.contains('search') || n.contains('grep')) return Icons.search_rounded;
    if (n.contains('web') || n.contains('fetch')) return Icons.public_rounded;
    return Icons.build_circle_outlined;
  }

  Color get _statusColor {
    final s = widget.t.status;
    return switch (s) {
      DshToolStatus.done => widget.t.isError ? Tech.bad : Tech.ok,
      DshToolStatus.error => Tech.bad,
      _ => widget.accent,
    };
  }

  String get _statusLabel {
    final s = widget.t.status;
    return switch (s) {
      DshToolStatus.done => widget.t.isError ? '失败' : '完成',
      DshToolStatus.error => '失败',
      _ => '执行中…',
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final sc = _statusColor;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: sc.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  Icon(_icon, size: 15, color: sc),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Tech.ink, fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (t.turn != null)
                    Text('T${t.turn}${t.step != null ? '·S${t.step}' : ''}',
                        style: const TextStyle(color: Tech.inkFaint, fontSize: 10)),
                  const SizedBox(width: 8),
                  Text(_statusLabel,
                      style: TextStyle(color: sc, fontSize: 10.5, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 2),
                  Icon(_open ? Icons.expand_less : Icons.expand_more, size: 15, color: Tech.inkDim),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (t.arguments.isNotEmpty) ...[
                    Text('参数', style: TextStyle(color: widget.accent, fontSize: 10.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SelectableText(
                        t.arguments,
                        style: const TextStyle(color: Tech.inkDim, fontSize: 11, fontFamily: 'monospace'),
                      ),
                    ),
                  ],
                  if ((t.result ?? '').isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text('结果', style: TextStyle(color: sc, fontSize: 10.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          t.result!,
                          style: const TextStyle(color: Tech.inkDim, fontSize: 11, fontFamily: 'monospace'),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _JobNote extends StatelessWidget {
  const _JobNote({required this.j, required this.accent});

  final DshJobNote j;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final bad = j.status.toLowerCase().contains('fail') || j.status.toLowerCase().contains('error');
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 22),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Colors.white.withValues(alpha: 0.035),
        border: Border.all(color: (bad ? Tech.bad : accent).withValues(alpha: 0.3), width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(bad ? Icons.error_outline_rounded : Icons.task_alt_rounded, size: 13,
              color: bad ? Tech.bad : accent),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${j.label} · ${j.status}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Tech.inkDim, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactionBar extends StatelessWidget {
  const _CompactionBar({required this.label, required this.detail, required this.accent});

  final String? label;
  final String? detail;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 20),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: LinearGradient(colors: [
          accent.withValues(alpha: 0.10),
          accent.withValues(alpha: 0.02),
        ]),
        border: Border.all(color: accent.withValues(alpha: 0.3), width: 0.7),
      ),
      child: Row(
        children: [
          Icon(Icons.compress_rounded, size: 14, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label ?? detail ?? '上下文已压缩',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Tech.inkDim, fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// 流式进行中的助手草稿（尾随光标呼吸）。
class _LiveBubble extends StatelessWidget {
  const _LiveBubble({required this.live, required this.skin});

  final DshLive live;
  final PlatformSkin skin;

  @override
  Widget build(BuildContext context) {
    final body = Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(right: 34, top: 4, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.88),
        decoration: BoxDecoration(
          color: skin.primary.withValues(alpha: 0.08),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(4),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(16),
          ),
          border: Border.all(color: skin.primary.withValues(alpha: 0.45), width: 0.9),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (live.reasoning.isNotEmpty) _ReasoningFold(text: live.reasoning, accent: skin.accent),
            if (live.text.isNotEmpty)
              SelectableText(
                live.text,
                style: const TextStyle(color: Tech.ink, fontSize: 14.5, height: 1.5),
              )
            else if (live.reasoning.isEmpty && live.tools.isEmpty)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 1.8, color: Tech.inkDim),
              ),
            for (final e in live.tools.entries)
              _ToolCard(
                t: DshToolActivity(e.key,
                    callId: e.value.$1, name: e.value.$2, arguments: e.value.$3),
                accent: skin.accent,
              ),
            const SizedBox(height: 4),
            _Caret(color: skin.accent),
          ],
        ),
      ),
    );
    return body;
  }
}

/// 呼吸光标。
class _Caret extends StatefulWidget {
  const _Caret({required this.color});

  final Color color;

  @override
  State<_Caret> createState() => _CaretState();
}

class _CaretState extends State<_Caret> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Container(
        width: 8,
        height: 14,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(2),
          color: widget.color.withValues(alpha: 0.25 + 0.65 * _c.value),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 元信息条（上下文油表 + token 累计 + todos 折叠）
// ═══════════════════════════════════════════════════════════════════════════

class _MetaStrip extends StatelessWidget {
  const _MetaStrip({required this.store, required this.skin});

  final DshStore store;
  final PlatformSkin skin;

  @override
  Widget build(BuildContext context) {
    final gauge = store.contextGauge;
    final tokens = store.tokenTotals;
    final todos = store.todos;
    final openTodos = todos.where((t) => t['status']?.toString() != 'completed').length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x145B9DFF), width: 0.6)),
      ),
      child: Row(
        children: [
          if (gauge != null)
            _GaugeChip(
              used: gauge.$1,
              max: gauge.$2,
              accent: skin.accent,
              label: '上下文 ${(gauge.$1 * 100 / gauge.$2).toStringAsFixed(0)}%',
            ),
          if (tokens != null) ...[
            const SizedBox(width: 8),
            Text(
              'in${_fmt(tokens['uncachedInputTokens'])} · out${_fmt(tokens['outputTokens'])}'
              '${tokens['cacheReadTokens'] != null ? ' · 缓${_fmt(tokens["cacheReadTokens"])}' : ''}',
              style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5),
            ),
          ],
          const Spacer(),
          if (todos.isNotEmpty)
            BouncyPress(
              scale: 0.94,
              onTap: () => _showTodos(context),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.checklist_rounded, size: 14, color: skin.accent),
                  const SizedBox(width: 4),
                  Text('待办 $openTodos/${todos.length}',
                      style: const TextStyle(color: Tech.inkDim, fontSize: 11)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static String _fmt(Object? v) {
    if (v is! num) return '?';
    return v >= 1000 ? '${(v / 1000).toStringAsFixed(1)}k' : '$v';
  }

  void _showTodos(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Text('任务清单', style: TextStyle(color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            for (final t in store.todos)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      switch (t['status']?.toString()) {
                        'completed' => Icons.check_circle_rounded,
                        'in_progress' => Icons.autorenew_rounded,
                        _ => Icons.radio_button_unchecked_rounded,
                      },
                      size: 16,
                      color: t['status']?.toString() == 'completed' ? Tech.ok : skin.accent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        t['content']?.toString() ?? t['text']?.toString() ?? '?',
                        style: TextStyle(
                          color: t['status']?.toString() == 'completed' ? Tech.inkFaint : Tech.ink,
                          fontSize: 13.5,
                          decoration: t['status']?.toString() == 'completed'
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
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

class _GaugeChip extends StatelessWidget {
  const _GaugeChip({required this.used, required this.max, required this.accent, required this.label});

  final int used;
  final int max;
  final Color accent;
  final String label;

  @override
  Widget build(BuildContext context) {
    final f = max > 0 ? (used / max).clamp(0.0, 1.0) : 0.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 44,
          height: 5,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: f, color: accent, backgroundColor: Colors.white.withValues(alpha: 0.08)),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 审批横幅
// ═══════════════════════════════════════════════════════════════════════════

class DshApprovalBanner extends StatelessWidget {
  const DshApprovalBanner({
    super.key,
    required this.approval,
    required this.skin,
    required this.onDecide,
  });

  final DshApproval approval;
  final PlatformSkin skin;
  final ValueChanged<bool> onDecide;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: GlassPanel(
        blur: true,
        tint: Tech.warn,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.shield_outlined, size: 16, color: Tech.warn),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '审批请求 · ${approval.toolName}',
                    style: const TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            if (approval.body.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 5, left: 24),
                child: Text(
                  approval.body,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tech.inkDim, fontSize: 12.5, height: 1.4),
                ),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: GlowButton(
                    label: '拒绝',
                    icon: Icons.close_rounded,
                    color: Tech.bad,
                    outlined: true,
                    onPressed: () => onDecide(false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: GlowButton(
                    label: '允许一次',
                    icon: Icons.check_rounded,
                    color: Tech.ok,
                    onPressed: () => onDecide(true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 队列 / 问答 / 后台任务条
// ═══════════════════════════════════════════════════════════════════════════

class _QueueStrip extends StatelessWidget {
  const _QueueStrip({required this.store, required this.skin});

  final DshStore store;
  final PlatformSkin skin;

  @override
  Widget build(BuildContext context) {
    final q = store.queue;
    if (q.isEmpty) return const SizedBox.shrink();
    return Container(
      constraints: const BoxConstraints(maxHeight: 120),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x145B9DFF), width: 0.6)),
      ),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        itemCount: q.length,
        itemBuilder: (context, i) {
          final e = q[i];
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Icon(Icons.hourglass_bottom_rounded, size: 13, color: skin.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '[${e.lane}] ${e.text.isEmpty ? '(空)' : e.text}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tech.inkDim, fontSize: 11.5),
                  ),
                ),
                _MiniAction(icon: Icons.edit_outlined, tip: '编辑', onTap: () => _edit(context, e)),
                _MiniAction(icon: Icons.bolt_rounded, tip: '插话', onTap: () => store.queueSteer(e)),
                _MiniAction(icon: Icons.delete_outline_rounded, tip: '移除', onTap: () => store.queueRemove(e)),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _edit(BuildContext context, DshQueueEntry e) async {
    final ctrl = TextEditingController(text: e.text);
    final t = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑排队消息'),
        content: TextField(controller: ctrl, maxLines: 4, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('保存')),
        ],
      ),
    );
    if (t != null && t.isNotEmpty) await store.queueEdit(e, t);
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({required this.icon, required this.tip, required this.onTap});

  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(padding: const EdgeInsets.all(5), child: Icon(icon, size: 15, color: Tech.inkDim)),
      ),
    );
  }
}

class _QuestionsCard extends StatelessWidget {
  const _QuestionsCard({required this.store, required this.skin});

  final DshStore store;
  final PlatformSkin skin;

  @override
  Widget build(BuildContext context) {
    final batches = store.questions.where((b) => b.state == 'open').toList();
    if (batches.isEmpty) return const SizedBox.shrink();
    return _QuestionPanel(batch: batches.first, store: store, skin: skin);
  }
}

class _QuestionPanel extends StatefulWidget {
  const _QuestionPanel({required this.batch, required this.store, required this.skin});

  final DshQuestionBatch batch;
  final DshStore store;
  final PlatformSkin skin;

  @override
  State<_QuestionPanel> createState() => _QuestionPanelState();
}

class _QuestionPanelState extends State<_QuestionPanel> {
  final Map<String, Set<int>> _picks = {};
  final Map<String, TextEditingController> _texts = {};

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final answers = <Map<String, dynamic>>[];
    for (final q in widget.batch.questions) {
      final picks = _picks[q.id] ?? {};
      if (q.multiSelect) {
        answers.add({
          'id': q.id,
          'answers': [for (final i in picks) q.options[i]],
        });
      } else if (picks.isNotEmpty) {
        final label = q.options[picks.first].$1;
        answers.add({'id': q.id, 'answer': {'label': label}});
      } else if (q.options.isEmpty) {
        final c = _texts[q.id];
        if (c != null && c.text.trim().isNotEmpty) {
          answers.add({'id': q.id, 'answer': {'text': c.text.trim()}});
        }
      }
    }
    await widget.store.answerQuestions(widget.batch, answers);
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.batch;
    final skin = widget.skin;
    return Container(
      constraints: const BoxConstraints(maxHeight: 300),
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Tech.warn.withValues(alpha: 0.08),
        border: Border.all(color: Tech.warn.withValues(alpha: 0.4), width: 0.8),
      ),
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final q in b.questions) ...[
            Row(
              children: [
                Icon(Icons.help_outline_rounded, size: 15, color: Tech.warn),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(q.question,
                      style: const TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
            if (q.detail != null && q.detail!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 21, top: 2),
                child: Text(q.detail!, style: const TextStyle(color: Tech.inkDim, fontSize: 12)),
              ),
            const SizedBox(height: 6),
            if (q.options.isEmpty)
              TextField(
                controller: _texts[q.id] ??= TextEditingController(),
                decoration: InputDecoration(hintText: '输入回答…', filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.05)),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < q.options.length; i++)
                    FilterChip(
                      selected: (_picks[q.id] ??= {}).contains(i),
                      label: Text(q.options[i].$1),
                      onSelected: (sel) => setState(() {
                        final set = _picks[q.id] ??= {};
                        if (q.multiSelect) {
                          sel ? set.add(i) : set.remove(i);
                        } else {
                          set
                            ..clear()
                            ..add(i);
                        }
                      }),
                    ),
                ],
              ),
            const SizedBox(height: 10),
          ],
          GlowButton(
            label: '提交回答',
            icon: Icons.send_rounded,
            color: skin.primary,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

/// 定时任务可收起框（复测 #9：学习 DSH web —— schedule/list 投影，
/// 不再把定时任务的提示词全文模拟成用户输入气泡）。
class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.store, required this.skin});

  final DshStore store;
  final PlatformSkin skin;

  String _timing(Map<String, dynamic> r) {
    final kind = r['kind']?.toString();
    switch (kind) {
      case 'after':
        return '延迟 ${(r['afterSeconds'] ?? 0)} 秒';
      case 'at':
        return '一次：${_t(r['scheduledAt'])}';
      case 'every':
        return '每 ${(r['everySeconds'] ?? 0) ~/ 60} 分钟';
      case 'daily':
        return '每天 ${r['time'] ?? ''}（${r['timeZone'] ?? ''}）';
      case 'weekly':
        return '每周 ${(r['weekdays'] as List?)?.join(',') ?? ''} ${r['time'] ?? ''}';
      case 'cron':
        return 'cron ${r['expression'] ?? ''}';
    }
    return (kind == null || kind.isEmpty) ? '定时' : kind;
  }

  static String _t(Object? iso) {
    final v = DateTime.tryParse(iso?.toString() ?? '');
    if (v == null) return iso?.toString() ?? '';
    final hh = v.hour.toString().padLeft(2, '0');
    final mm = v.minute.toString().padLeft(2, '0');
    return '${v.month}/${v.day} $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final items = store.schedules;
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x145B9DFF), width: 0.6)),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: store.toggleSchedulesOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 13, color: skin.accent),
                  const SizedBox(width: 7),
                  Text('定时任务（${items.length}）',
                      style: const TextStyle(color: Tech.inkDim, fontSize: 11.5, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  AnimatedRotation(
                    turns: store.schedulesOpen ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(Icons.expand_more_rounded, size: 15, color: Tech.inkFaint),
                  ),
                ],
              ),
            ),
          ),
          if (store.schedulesOpen)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Column(
                children: [
                  for (final r in items)
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        color: Colors.white.withValues(alpha: 0.05),
                        border: Border.all(color: skin.accent.withValues(alpha: 0.3), width: 0.7),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r['title']?.toString() ?? '任务',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Tech.ink, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 1),
                                Text(_timing(r),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                              ],
                            ),
                          ),
                          InkWell(
                            onTap: () => store.deleteSchedule(r['id']?.toString() ?? ''),
                            child: const Icon(Icons.delete_outline_rounded, size: 15, color: Tech.bad),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _JobsStrip extends StatelessWidget {
  const _JobsStrip({required this.store, required this.skin});

  final DshStore store;
  final PlatformSkin skin;

  @override
  Widget build(BuildContext context) {
    final jobs = store.jobs;
    if (jobs.isEmpty) return const SizedBox.shrink();
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x145B9DFF), width: 0.6)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final j in jobs)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: Colors.white.withValues(alpha: 0.05),
                  border: Border.all(color: skin.accent.withValues(alpha: 0.3), width: 0.7),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.work_outline_rounded, size: 12, color: skin.accent),
                    const SizedBox(width: 5),
                    Text(
                      '${j['title'] ?? j['kind'] ?? '任务'} · ${j['status'] ?? ''}',
                      style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => store.killJob(j['jobId']?.toString() ?? ''),
                      child: const Icon(Icons.close_rounded, size: 13, color: Tech.bad),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 输入栏
// ═══════════════════════════════════════════════════════════════════════════

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.store,
    required this.skin,
    required this.controller,
    required this.steer,
    required this.hasFiles,
    required this.listening,
    required this.onSteerToggle,
    required this.onSend,
    required this.onUpload,
    required this.onVoice,
    required this.onInterrupt,
    required this.onModel,
  });

  final DshStore store;
  final PlatformSkin skin;
  final TextEditingController controller;
  final bool steer;
  final bool hasFiles;
  final bool listening;
  final VoidCallback onSteerToggle;
  final VoidCallback onSend;
  final VoidCallback onUpload;
  final VoidCallback onVoice;
  final VoidCallback onInterrupt;
  final VoidCallback onModel;

  @override
  Widget build(BuildContext context) {
    // 复测 #6：输入框重排——调模型/上传/插话三个次级按钮竖排在左侧一列，
    // 输入框最小高度与按钮列对齐（84），不再「输入框单独高出去一截」；
    // 发送/打断仍是唯一主操作，右侧 44 圆钮垂直居中。
    const barH = 84.0;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasFiles)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 4),
                  child: Text('📎 附件待发送', style: TextStyle(color: skin.accent, fontSize: 11)),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 竖排按钮列：模型 / 上传 / 插话
                SizedBox(
                  width: 36,
                  height: barH,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _sideBtn(
                        tip: '模型 / 预设',
                        icon: Icons.tune_rounded,
                        iconColor: skin.accent,
                        onTap: onModel,
                      ),
                      _sideBtn(
                        tip: '上传附件',
                        icon: Icons.attach_file_rounded,
                        onTap: onUpload,
                      ),
                      _sideBtn(
                        tip: steer ? '插话模式：开（点此关闭）' : '插话模式：关（点此开启）',
                        icon: Icons.bolt_rounded,
                        active: steer,
                        activeColor: skin.accent,
                        onTap: onSteerToggle,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    constraints: const BoxConstraints(minHeight: barH),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: steer ? skin.accent.withValues(alpha: 0.7) : Colors.white.withValues(alpha: 0.14),
                        width: steer ? 1.2 : 0.8,
                      ),
                      color: Colors.white.withValues(alpha: 0.05),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: controller,
                            minLines: 1,
                            maxLines: 5,
                            textInputAction: TextInputAction.newline,
                            style: const TextStyle(color: Tech.ink, fontSize: 14.5),
                            decoration: InputDecoration(
                              hintText: steer ? '插话到当前步骤…' : '发送给大肥鱼…',
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            ),
                          ),
                        ),
                        Tooltip(
                          message: listening ? '停止语音' : '语音输入',
                          child: InkWell(
                            onTap: onVoice,
                            borderRadius: BorderRadius.circular(14),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Icon(
                                listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                                size: 18,
                                color: listening ? Tech.bad : Tech.inkDim,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                // 发送 / 打断
                store.activeRunning
                    ? Tooltip(
                        message: '打断本轮',
                        child: BouncyPress(
                          scale: 0.9,
                          onTap: onInterrupt,
                          child: Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Tech.bad.withValues(alpha: 0.18),
                              border: Border.all(color: Tech.bad.withValues(alpha: 0.7), width: 1),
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
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(colors: [skin.primary, Color.lerp(skin.primary, Colors.white, 0.3)!]),
                            boxShadow: [
                              BoxShadow(color: skin.primary.withValues(alpha: 0.5), blurRadius: 14, offset: const Offset(0, 4)),
                            ],
                          ),
                          child: const Icon(Icons.arrow_upward_rounded, color: Color(0xFF03101F), size: 22),
                        ),
                      ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 竖排按钮（28 高：图标区紧凑，三枚正好填满 84 列）。
  Widget _sideBtn({
    required String tip,
    required IconData icon,
    required VoidCallback onTap,
    Color? iconColor,
    bool active = false,
    Color? activeColor,
  }) {
    final c = active ? (activeColor ?? Tech.cyan) : (iconColor ?? Tech.inkDim);
    return Tooltip(
      message: tip,
      child: BouncyPress(
        scale: 0.9,
        onTap: onTap,
        child: Container(
          width: 36,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            color: active
                ? (activeColor ?? Tech.cyan).withValues(alpha: 0.2)
                : Colors.white.withValues(alpha: 0.05),
            border: Border.all(
                color: active
                    ? (activeColor ?? Tech.cyan).withValues(alpha: 0.8)
                    : Colors.white.withValues(alpha: 0.12),
                width: 0.8),
          ),
          child: Icon(icon, size: 16, color: c),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 模型 / 预设 sheet
// ═══════════════════════════════════════════════════════════════════════════

Future<void> _showModelSheet(BuildContext context, DshStore store) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => AnimatedBuilder(
      animation: store,
      builder: (ctx, _) {
        final catalog = store.catalog;
        final groups = catalog?['groups'];
        // 复测 #12：选择态在 modelSelection.next（活体实证形状
        // {lastUsed, next:{provider,model,reasoningEffort}}），旧读顶层键全 null。
        final sel = store.modelSelection;
        final selectedProvider = sel['provider']?.toString() ??
            (catalog?['default'] is Map<String, dynamic> ? (catalog?['default'] as Map<String, dynamic>)['provider']?.toString() : null);
        final selectedModel = sel['model']?.toString() ??
            (catalog?['default'] is Map<String, dynamic> ? (catalog?['default'] as Map<String, dynamic>)['model']?.toString() : null);
        final currentEffort = sel['reasoningEffort']?.toString();
        return SafeArea(
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.62,
            minChildSize: 0.4,
            maxChildSize: 0.92,
            builder: (ctx, scroll) => ListView(
              controller: scroll,
              padding: const EdgeInsets.all(16),
              children: [
                const Text('模型', style: TextStyle(color: Tech.ink, fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('当前：${store.currentModel ?? '默认'}',
                    style: const TextStyle(color: Tech.inkDim, fontSize: 12)),
                const SizedBox(height: 10),
                // 复测 #9：模型选择对齐 DSH web —— catalog 形状为
                // groups[{id(=provider), name, models[{id, name, reasoning{efforts}}}]}]，
                // 当前选中来自 projections.values['modelSelection']（缺省用 catalog['default']）。
                // 旧实现读不存在的 providers 键 → 永远空列表（摆设）。
                if (groups is List)
                  for (final g in groups)
                    if (g is Map<String, dynamic>) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 4),
                        child: Text(
                          g['name']?.toString() ?? g['id']?.toString() ?? '?',
                          style: TextStyle(color: PlatformSkin.dsh.accent, fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      for (final m in (g['models'] is List ? g['models'] as List : const []))
                        if (m is Map<String, dynamic>)
                          ListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            leading: Icon(
                              (selectedModel == m['id']?.toString() &&
                                      selectedProvider == g['id']?.toString())
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_off,
                              size: 16,
                              color: PlatformSkin.dsh.primary,
                            ),
                            title: Text(m['name']?.toString() ?? m['id']?.toString() ?? '?',
                                style: const TextStyle(color: Tech.ink, fontSize: 13.5)),
                            subtitle: m['description']?.toString() == null
                                ? null
                                : Text(m['description']!.toString(),
                                    maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Tech.inkFaint, fontSize: 11)),
                            onTap: () {
                              // 复测 #12：effort 只在目标模型确实支持该档位时才带
                              // （glm-5.4 reasoning=null，带 max 会被引擎拒绝）
                              final r = m['reasoning'];
                              final ids = r is Map<String, dynamic> && r['efforts'] is List
                                  ? [for (final e in (r['efforts'] as List))
                                      if (e is Map<String, dynamic>) e['id']?.toString() ?? '']
                                  : const <String>[];
                              final eff =
                                  currentEffort != null && ids.contains(currentEffort)
                                      ? currentEffort
                                      : (ids.isEmpty ? null : ids.first);
                              store.selectModel(
                                provider: g['id']?.toString() ?? '',
                                model: m['id']?.toString() ?? '',
                                effort: eff,
                              );
                            },
                          ),
                    ]
                else
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('模型目录加载中 / 不可用', style: TextStyle(color: Tech.inkDim, fontSize: 12.5)),
                  ),
                // 思考强度：档位来自 catalog 选中模型的 reasoning.efforts
                // （活体实证 glm-5.3 = low/high/max；旧硬编码 off/low/medium/high
                // 会发出桌面不认的档位 → 「思考强度不起作用」）。
                Builder(builder: (ctx) {
                  final efforts = store.effortOptions;
                  if (efforts.isEmpty) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 8),
                      const Text('思考强度', style: TextStyle(color: Tech.ink, fontSize: 14, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final e in efforts)
                            ChoiceChip(
                              label: Text(e),
                              selected: currentEffort == e,
                              onSelected: (_) {
                                final s = store.modelSelection;
                                if (s['provider'] == null || s['model'] == null) return;
                                store.selectModel(
                                  provider: s['provider']?.toString() ?? '',
                                  model: s['model']?.toString() ?? '',
                                  effort: e,
                                );
                              },
                            ),
                        ],
                      ),
                    ],
                  );
                }),
                // 权限预设（复测 #12：走 commands/execute + agentId 必填；
                // 选中态回显投影 permissions.currentValue）
                if (store.permissionPresets.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('权限预设${store.permissionValue == null ? '' : '（当前 ${store.permissionValue}）'}',
                      style: const TextStyle(color: Tech.ink, fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final p in store.permissionPresets)
                        ActionChip(
                          label: Text(
                            '${p['name']?.toString() ?? p['value']?.toString() ?? '?'}'
                            '${store.permissionValue == (p['value'] ?? p['id'])?.toString() ? ' ✓' : ''}',
                            style: TextStyle(
                              fontSize: 12,
                              color: store.permissionValue == (p['value'] ?? p['id'])?.toString()
                                  ? PlatformSkin.dsh.accent
                                  : Tech.ink,
                            ),
                          ),
                          onPressed: () =>
                              store.applyPermissionPreset((p['value'] ?? p['id'] ?? '').toString()),
                        ),
                    ],
                  ),
                ],
                // Agent 预设
                if (store.presets.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Text('Agent 预设',
                      style: TextStyle(color: Tech.ink, fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  for (final p in store.presets)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.badge_outlined, size: 16, color: Tech.inkDim),
                      title: Text(p['name']?.toString() ?? p['id']?.toString() ?? '?',
                          style: const TextStyle(color: Tech.ink, fontSize: 13)),
                      subtitle: p['description']?.toString() == null
                          ? null
                          : Text(p['description']!.toString(),
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Tech.inkFaint, fontSize: 11)),
                      onTap: () => store.createSession(agentPreset: p['id']?.toString()),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

// ═══════════════════════════════════════════════════════════════════════════
// 侧边栏：只放对话（搜索 / 新建 / 置顶 / 归档 / 分叉 / 重命名）
// ═══════════════════════════════════════════════════════════════════════════

class _DshSidebar extends StatefulWidget {
  const _DshSidebar({required this.store, required this.onToast});

  final DshStore store;
  final void Function(String) onToast;

  @override
  State<_DshSidebar> createState() => _DshSidebarState();
}

class _DshSidebarState extends State<_DshSidebar> {
  String _query = '';
  bool _showArchived = false;
  List<(String, String, String)>? _hits; // 全文搜索结果

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final skin = PlatformSkin.dsh;
    return Drawer(
      backgroundColor: const Color(0xF5040F26),
      shape: const Border(
        right: BorderSide(color: Color(0x335B9DFF), width: 0.8),
      ),
      child: SafeArea(
        child: Column(
          children: [
            // 头部：吉祥物 + 新建 + 搜索
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 40,
                    child: MascotMedia(mascot: Mascot.whale, size: 40, headOnly: true),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('对话', style: glowText(skin.glow, size: 17)),
                  ),
                  BouncyPress(
                    scale: 0.9,
                    onTap: () async {
                      Navigator.pop(context);
                      await store.createSession();
                    },
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        gradient: LinearGradient(colors: [skin.primary, Color.lerp(skin.primary, Colors.white, 0.3)!]),
                      ),
                      child: const Icon(Icons.add_rounded, size: 20, color: Color(0xFF03101F)),
                    ),
                  ),
                ],
              ),
            ),
            // 搜索（本地 + 全文）
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: TextField(
                style: const TextStyle(color: Tech.ink, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: '搜索对话 / 全文检索',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.05),
                ),
                onChanged: (v) async {
                  setState(() {
                    _query = v;
                    _hits = null;
                  });
                  if (v.trim().length >= 2) {
                    final hits = await store.fullTextSearch(v.trim());
                    if (mounted && v.trim() == _query.trim()) {
                      setState(() => _hits = hits.isEmpty ? null : hits);
                    }
                  }
                },
              ),
            ),
            // 全文搜索命中
            if (_hits != null)
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(8, 6, 8, 2),
                      child: Text('全文命中（session/search）',
                          style: TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                    ),
                    for (final h in _hits!)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.manage_search_rounded, size: 16, color: Tech.inkDim),
                        title: Text(h.$3, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Tech.ink, fontSize: 13)),
                        subtitle: Text(h.$2, maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Tech.inkFaint, fontSize: 11)),
                        onTap: () {
                          Navigator.pop(context);
                          store.open(h.$1);
                        },
                      ),
                  ],
                ),
              )
            else ...[
              // 会话列表
              Expanded(
                child: AnimatedBuilder(
                  animation: store,
                  builder: (context, _) {
                    final list = store.search(_query);
                    return ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: list.length + 1,
                      itemBuilder: (context, i) {
                        if (i == list.length) return _archivedTile(context, store, skin);
                        final r = list[i];
                        final active = store.active == r.sessionId;
                        return _SessionTile(
                          row: r,
                          title: store.titleOf(r.sessionId),
                          active: active,
                          running: store.isRunning(r.sessionId),
                          pinned: store.pinned.contains(r.sessionId),
                          accent: skin.accent,
                          primary: skin.primary,
                          onOpen: () {
                            Navigator.pop(context);
                            store.open(r.sessionId);
                          },
                          onRename: () => _rename(context, r.sessionId),
                          onPin: () => store.togglePin(r.sessionId),
                          onArchive: () => store.archive(r.sessionId),
                          onFork: () => store.fork(r.sessionId),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
            // 底部：刷新 + 断开
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      await store.refreshSessions();
                      widget.onToast('已刷新');
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 15),
                    label: const Text('刷新', style: TextStyle(fontSize: 12)),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.store.adapter.disconnect();
                    },
                    icon: const Icon(Icons.wifi_off_rounded, size: 15),
                    label: const Text('断开', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _archivedTile(BuildContext context, DshStore store, PlatformSkin skin) {
    final archived = store.archivedSessions;
    if (archived.isEmpty && !_showArchived) return const SizedBox.shrink();
    return Column(
      children: [
        ListTile(
          dense: true,
          leading: Icon(
            _showArchived ? Icons.expand_less : Icons.expand_more,
            size: 16,
            color: Tech.inkDim,
          ),
          title: Text('已归档 (${archived.length})',
              style: const TextStyle(color: Tech.inkDim, fontSize: 12.5)),
          onTap: () => setState(() => _showArchived = !_showArchived),
        ),
        if (_showArchived)
          for (final r in archived)
            ListTile(
              dense: true,
              leading: const Icon(Icons.inventory_2_outlined, size: 15, color: Tech.inkFaint),
              title: Text(store.titleOf(r.sessionId),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tech.inkDim, fontSize: 12.5)),
              trailing: IconButton(
                icon: const Icon(Icons.unarchive_rounded, size: 15),
                onPressed: () => store.unarchive(r.sessionId),
              ),
              onTap: () {
                Navigator.pop(context);
                store.open(r.sessionId);
              },
            ),
      ],
    );
  }

  Future<void> _rename(BuildContext context, String id) async {
    final ctrl = TextEditingController(text: widget.store.titleOf(id));
    final t = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名对话'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('保存')),
        ],
      ),
    );
    if (t != null && t.isNotEmpty) await widget.store.rename(id, t);
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile({
    required this.row,
    required this.title,
    required this.active,
    required this.running,
    required this.pinned,
    required this.accent,
    required this.primary,
    required this.onOpen,
    required this.onRename,
    required this.onPin,
    required this.onArchive,
    required this.onFork,
  });

  final DshSessionRow row;
  final String title;
  final bool active;
  final bool running;
  final bool pinned;
  final Color accent;
  final Color primary;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onPin;
  final VoidCallback onArchive;
  final VoidCallback onFork;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: active ? primary.withValues(alpha: 0.16) : Colors.transparent,
        border: Border.all(color: active ? primary.withValues(alpha: 0.5) : Colors.transparent, width: 0.8),
      ),
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: running
            ? Icon(Icons.waves_rounded, size: 17, color: accent)
            : Icon(pinned ? Icons.push_pin_rounded : Icons.chat_bubble_outline_rounded,
                size: 16, color: pinned ? accent : Tech.inkFaint),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: active ? Tech.ink : Tech.inkDim, fontSize: 13.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500)),
        subtitle: row.cwd == null ? null : Text(row.cwd!,
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Tech.inkFaint, fontSize: 10)),
        onTap: onOpen,
        onLongPress: () => _menu(context),
        trailing: PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded, size: 15, color: Tech.inkFaint),
          itemBuilder: (ctx) => const [
            PopupMenuItem(value: 'rename', child: Text('重命名')),
            PopupMenuItem(value: 'pin', child: Text('置顶/取消置顶')),
            PopupMenuItem(value: 'fork', child: Text('从此处分叉')),
            PopupMenuItem(value: 'archive', child: Text('归档')),
          ],
          onSelected: (v) => switch (v) {
            'rename' => onRename(),
            'pin' => onPin(),
            'fork' => onFork(),
            'archive' => onArchive(),
            _ => null,
          },
        ),
      ),
    );
  }

  void _menu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined, size: 18),
              title: const Text('重命名', style: TextStyle(fontSize: 13.5)),
              onTap: () {
                Navigator.pop(ctx);
                onRename();
              },
            ),
            ListTile(
              leading: const Icon(Icons.push_pin_outlined, size: 18),
              title: const Text('置顶 / 取消置顶', style: TextStyle(fontSize: 13.5)),
              onTap: () {
                Navigator.pop(ctx);
                onPin();
              },
            ),
            ListTile(
              leading: const Icon(Icons.call_split_rounded, size: 18),
              title: const Text('从此处分叉为新对话', style: TextStyle(fontSize: 13.5)),
              onTap: () {
                Navigator.pop(ctx);
                onFork();
              },
            ),
            ListTile(
              leading: const Icon(Icons.inventory_2_outlined, size: 18),
              title: const Text('归档', style: TextStyle(fontSize: 13.5)),
              onTap: () {
                Navigator.pop(ctx);
                onArchive();
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 调试抽屉（end drawer：连接日志 + 插件管理）
// ═══════════════════════════════════════════════════════════════════════════

class _DshDebugDrawer extends StatefulWidget {
  const _DshDebugDrawer({required this.store});

  final DshStore store;

  @override
  State<_DshDebugDrawer> createState() => _DshDebugDrawerState();
}

class _DshDebugDrawerState extends State<_DshDebugDrawer> {
  List<dynamic>? _plugins;

  @override
  void initState() {
    super.initState();
    _loadPlugins();
  }

  Future<void> _loadPlugins() async {
    final c = widget.store.adapter.client;
    if (c == null) return;
    try {
      final raw = await c.pluginManagerListPlugins();
      setState(() => _plugins = raw is List ? raw : null);
    } catch (_) {
      setState(() => _plugins = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final skin = PlatformSkin.dsh;
    return Drawer(
      backgroundColor: const Color(0xF5040F26),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            Text('DSH 工作台', style: glowText(skin.glow, size: 16)),
            const SizedBox(height: 6),
            Text('地址：${store.adapter.debugBaseUrl ?? '-'}',
                style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
            const Divider(height: 20),
            // 插件管理
            Row(
              children: [
                Icon(Icons.extension_rounded, size: 16, color: skin.accent),
                const SizedBox(width: 8),
                Text('插件 (${_plugins?.length ?? '…'})',
                    style: const TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
                const Spacer(),
                IconButton(icon: const Icon(Icons.refresh, size: 15), onPressed: _loadPlugins),
              ],
            ),
            if (_plugins == null)
              const Text('加载中…', style: TextStyle(color: Tech.inkDim, fontSize: 11.5))
            else if (_plugins!.isEmpty)
              const Text('（无插件或网关未开放 pluginManager）',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 11.5))
            else
              for (final p in _plugins!)
                if (p is Map<String, dynamic>)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      p['enabled'] == true ? Icons.toggle_on_rounded : Icons.toggle_off_rounded,
                      color: p['enabled'] == true ? Tech.ok : Tech.inkFaint,
                    ),
                    title: Text(p['name']?.toString() ?? p['id']?.toString() ?? '?',
                        style: const TextStyle(color: Tech.ink, fontSize: 12.5)),
                    onTap: () => store.run(() async {
                      await store.adapter.client?.setPluginEnabled(
                          p['id']?.toString() ?? '', p['enabled'] != true);
                      await _loadPlugins();
                    }, ok: '已切换插件'),
                  ),
            const Divider(height: 20),
            Text('连接日志', style: const TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            for (final l in store.debug.takeLast(30))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: Text(l, style: const TextStyle(color: Tech.inkFaint, fontSize: 10, fontFamily: 'monospace')),
              ),
          ],
        ),
      ),
    );
  }
}

extension _TakeLastX<T> on List<T> {
  Iterable<T> takeLast(int n) => length <= n ? this : skip(length - n);
}
