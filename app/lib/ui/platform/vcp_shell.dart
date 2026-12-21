import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../design/effects.dart';
import '../../state/app_controller.dart';
import '../../vcp/vcp_bridge_client.dart';
import '../mascot_media.dart';
import '../mascots.dart';
import '../portal_button.dart';
import '../widgets/glm_gauge.dart';

/// 守岸人 · VCP 交流 —— 按「最初始只有 VCP 时」的视觉还原。
///
/// 色板取自 ShorekeeperWeb/public/index.html：深海蓝 `#03101f` 底 + 青
/// `#4fd8ff` 光。数据面沿用 legacy 桥 API（/api/state /topics /send
/// /interrupt /edit /events SSE + /api/usage 油表 + /file 本地代理）。
///
/// 复测落地：
/// - #5 会话（话题）列表：滚动不再超框；收起 + 新建按钮；顶栏去掉右侧两按钮；
///   长按消息 → 复制 / 编辑回复 / 重新回复 / 删除回复（桥未提供删除端点时明示）。
/// - #6 工具调用：`<<<[TOOL_REQUEST]>>>…<<<[END_TOOL_REQUEST]>>>` 渲染为
///   可折叠工具卡（legacy details.tool 同款）；表情包 = `file://` 图片经桥
///   `/file?path=` 代理显示；支持 HTML 标签（加粗/斜体/划线等）转 Markdown。
/// - #7 动态背景：深海数据流 + 波线浪花常驻动画；输入栏上缘浪花分隔条。
class VcpShell extends StatefulWidget {
  const VcpShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<VcpShell> createState() => _VcpShellState();
}

class _VcpShellState extends State<VcpShell> {
  static const Color cyan = Color(0xFF4FD8FF); // 青光
  static const Color cyanDim = Color(0xFF8CA6C9);
  static const Color cyanFaint = Color(0xFF4F6688);

  final _input = TextEditingController();
  final _scroll = ScrollController();

  VcpState? _state;
  VcpTopics? _topics;
  GlmUsage? _usage;
  String? _usageError;
  List<VcpMessage> _messages = [];
  String? _error;
  bool _sending = false;
  bool get _busy => _state?.busy ?? false;

  StreamSubscription<VcpSseEvent>? _sseSub;
  Timer? _sseRetry;
  int _sseBackoffMs = 2000;
  bool _disposed = false;

  VcpBridgeClient get _bridge => widget.controller.vcp;

  @override
  void initState() {
    super.initState();
    _refreshAll();
    _listenSse();
  }

  @override
  void dispose() {
    _disposed = true;
    _sseSub?.cancel();
    _sseRetry?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    try {
      final st = await _bridge.fetchState();
      final tp = await _bridge.fetchTopics();
      if (mounted) {
        setState(() {
          _state = st;
          _topics = tp;
          _error = null;
        });
      }
      _loadUsage();
    } on VcpBridgeException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _loadUsage({bool force = false}) async {
    try {
      final u = await _bridge.fetchUsage(force: force);
      if (mounted) {
        setState(() {
          _usage = u;
          _usageError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _usageError = '油表暂不可用：$e');
    }
  }

  /// 前台 SSE（history 全量消息）；onError 指数退避重连（legacy 同款）。
  void _listenSse() {
    _sseSub?.cancel();
    _sseSub = _bridge.connectEvents().listen((e) {
      if (_disposed) return;
      switch (e.event) {
        case 'history':
          final msgs = e.json?['messages'];
          if (msgs is List) {
            setState(() {
              _messages = [
                for (final m in msgs)
                  if (m is Map<String, dynamic>) VcpMessage.fromJson(m),
              ];
              _sseBackoffMs = 2000;
            });
            _scrollBottom();
          }
        case 'chat-end':
          setState(() {
            _state = _state == null
                ? null
                : VcpState(
                    model: _state!.model,
                    topicId: _state!.topicId,
                    messageCount: _state!.messageCount,
                    busy: false,
                  );
          });
        case 'topic-activity':
          _bridge.fetchState().then((st) {
            if (mounted) setState(() => _state = st);
          }, onError: (Object _) {});
      }
    }, onError: (Object e) {
      if (_disposed) return;
      _sseRetry?.cancel();
      _sseRetry = Timer(Duration(milliseconds: _sseBackoffMs), () {
        if (_disposed) return;
        _sseBackoffMs = (_sseBackoffMs * 2).clamp(2000, 30000);
        _listenSse();
      });
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy || _sending) return;
    setState(() {
      _sending = true;
      _input.clear();
    });
    try {
      await _bridge.send(text);
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '发送失败：$e';
          _input.text = text;
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _interrupt() async {
    try {
      await _bridge.interrupt();
    } catch (e) {
      if (mounted) setState(() => _error = '打断失败：$e');
    }
  }

  Future<void> _regen() async {
    try {
      await _bridge.regenerate();
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = '重发失败：$e');
    }
  }

  Future<void> _editMessage(VcpMessage m, String newText) async {
    try {
      await _bridge.editMessage(m.id, newText, regen: true);
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = '编辑失败：$e');
    }
  }

  Future<void> _switchTopic(VcpTopic t) async {
    try {
      await _bridge.switchTopic(t.id);
      if (mounted) {
        setState(() {
          _messages = [];
          _state = _state == null
              ? null
              : VcpState(
                  model: _state!.model,
                  topicId: t.id,
                  messageCount: 0,
                  busy: _state!.busy,
                );
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '切换话题失败：$e');
    }
  }

  Future<void> _createTopic() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建话题'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '话题名称'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('创建')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await _bridge.createTopic(name);
      await _refreshAll();
    } catch (e) {
      if (mounted) setState(() => _error = '新建话题失败：$e');
    }
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    });
  }

  // ═══════════════ build ═══════════════

  @override
  Widget build(BuildContext context) {
    final topicName = _topics?.topics
            .where((t) => t.id == _state?.topicId)
            .firstOrNull?.name ??
        _state?.topicId ??
        '…';
    return Container(
      // 深海蓝全域底色（最初始 VCP 视觉）
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF03101F), Color(0xFF04162E), Color(0xFF03101F)],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Container(
            decoration: const BoxDecoration(
              color: Color(0xB803101F),
              border: Border(bottom: BorderSide(color: Color(0x334FD8FF), width: 0.6)),
            ),
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 52,
                child: Row(
                  children: [
                    const SizedBox(width: 10),
                    const PortalButton(color: cyan),
                    const SizedBox(width: 6),
                    // 守岸人头像（VCP 本体）
                    Container(
                      width: 34,
                      height: 34,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: cyan.withValues(alpha: 0.8), width: 1.2),
                        boxShadow: [BoxShadow(color: cyan.withValues(alpha: 0.35), blurRadius: 12)],
                      ),
                      child: ClipOval(
                        child: Image.asset('assets/img/shorekeeper_avatar.png', fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(width: 10),
                    // 复测 #5：去掉顶栏右侧两个按钮（打断/重发 + 刷新）——
                    // 打断挪到输入栏、刷新挪进油表卡、重发进长按菜单
                    Expanded(
                      child: BouncyPress(
                        scale: 0.95,
                        onTap: _showTopicPicker,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('守岸人 · VCP', style: glowText(cyan, size: 15.5)),
                            Row(
                              children: [
                                Flexible(
                                  child: Text('话题：$topicName',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: cyanDim, fontSize: 11)),
                                ),
                                const Icon(Icons.expand_more, size: 13, color: cyanDim),
                              ],
                            ),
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
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 复测 #7：深海动态背景（数据流 + 波线浪花），常驻动画
              const Positioned.fill(
                child: IgnorePointer(child: RepaintBoundary(child: VcpAmbient())),
              ),
              Column(
                children: [
                  if (_error != null)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: const Color(0xFFFF5C7A).withValues(alpha: 0.1),
                        border: Border.all(color: const Color(0xFFFF5C7A).withValues(alpha: 0.4), width: 0.7),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, size: 15, color: Color(0xFFFF5C7A)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(_error!,
                                style: const TextStyle(color: Color(0xFFFF5C7A), fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                  if (_usage != null)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: Colors.white.withValues(alpha: 0.04),
                        border: Border.all(color: cyan.withValues(alpha: 0.25), width: 0.7),
                      ),
                      // 复测 #4：手动刷新 + 收起不占空间 + 刷新时间显示
                      child: GlmGauge(
                        usage: _usage!,
                        compact: true,
                        onRefresh: () => _loadUsage(force: true),
                      ),
                    )
                  else if (_usageError != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      child: Text(_usageError!,
                          style: const TextStyle(color: cyanDim, fontSize: 11.5)),
                    ),
                  Expanded(
                    child: _messages.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const MascotMedia(mascot: Mascot.whale, size: 96),
                                const SizedBox(height: 8),
                                Text('连接守岸人中…（等待桥 history 事件）',
                                    style: TextStyle(color: cyan.withValues(alpha: 0.75), fontSize: 12.5)),
                              ],
                            ),
                          )
                        : TechScrollFeedback(
                            color: cyan,
                            child: ListView.builder(
                              controller: _scroll,
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                              itemCount: _messages.length,
                              itemBuilder: (context, i) => _bubble(context, _messages[i]),
                            ),
                          ),
                  ),
                  _waveDivider(),
                  _inputBar(context),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 输入栏上缘的浪花分隔条（复测 #7：聊天框动态浪花）。
  Widget _waveDivider() {
    return SizedBox(
      height: 10,
      child: RepaintBoundary(
        child: CustomPaint(painter: _WaveDividerPainter(color: cyan)),
      ),
    );
  }

  Widget _bubble(BuildContext context, VcpMessage m) {
    final isUser = m.isUser;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: BouncyPress(
        scale: 0.985,
        onLongPress: () => _messageActions(m),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
          decoration: BoxDecoration(
            gradient: isUser
                ? LinearGradient(colors: [
                    cyan.withValues(alpha: 0.2),
                    cyan.withValues(alpha: 0.08),
                  ])
                : null,
            color: isUser ? null : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(isUser ? 16 : 4),
              bottomRight: Radius.circular(isUser ? 4 : 16),
            ),
            border: Border.all(
              color: isUser ? cyan.withValues(alpha: 0.5) : Colors.white.withValues(alpha: 0.1),
              width: 0.7,
            ),
          ),
          // 复测 #6：工具调用折叠框 + 表情包图片 + HTML 标签（Markdown）
          child: VcpMessageBody(content: m.content, isUser: isUser, bridge: _bridge),
        ),
      ),
    );
  }

  // ═══════════════ 复测 #5：长按消息 → 操作菜单 ═══════════════

  Future<void> _messageActions(VcpMessage m) async {
    final preview = m.content.replaceAll('\n', ' ');
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF60A1B33),
            border: Border.all(color: cyan.withValues(alpha: 0.3), width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                    preview.length > 42 ? '${preview.substring(0, 42)}…' : preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: cyanFaint, fontSize: 11)),
              ),
              _actionTile(ctx, Icons.copy_rounded, '选择复制', () async {
                await Clipboard.setData(ClipboardData(text: m.content));
                if (ctx.mounted) Navigator.pop(ctx);
                _toast('已复制到剪贴板');
              }),
              if (m.isUser)
                _actionTile(ctx, Icons.edit_rounded, '编辑回复（编辑后重新生成）', () {
                  Navigator.pop(ctx);
                  _editDialog(m);
                }),
              _actionTile(ctx, Icons.replay_rounded, '重新回复', () {
                Navigator.pop(ctx);
                _regen();
              }, note: m.isUser ? '对最近一条回复重新生成' : null),
              _actionTile(ctx, Icons.delete_outline_rounded, '删除回复', null,
                  note: '桥（ShorekeeperWeb v0.3.7）未提供删除端点，暂不可用'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionTile(BuildContext ctx, IconData icon, String label, VoidCallback? onTap,
      {String? note}) {
    final enabled = onTap != null;
    return ListTile(
      dense: true,
      enabled: enabled,
      leading: Icon(icon, size: 17, color: enabled ? cyan : cyanFaint),
      title: Text(label,
          style: TextStyle(
              color: enabled ? const Color(0xFFE8F2FF) : cyanFaint, fontSize: 13.5)),
      subtitle: note == null
          ? null
          : Text(note, style: const TextStyle(color: cyanFaint, fontSize: 11)),
      onTap: onTap,
    );
  }

  Future<void> _editDialog(VcpMessage m) async {
    final ctrl = TextEditingController(text: m.content);
    final newText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑回复'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 6,
          minLines: 2,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('保存并重新生成')),
        ],
      ),
    );
    if (newText == null || newText.isEmpty || newText == m.content) return;
    await _editMessage(m, newText);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
  }

  // ═══════════════ 输入栏（复测 #5：打断按钮移到此处） ═══════════════

  Widget _inputBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: cyan.withValues(alpha: 0.35), width: 0.8),
                color: Colors.white.withValues(alpha: 0.04),
              ),
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                enabled: !_busy,
                style: const TextStyle(color: Color(0xFFE8F2FF), fontSize: 14.5),
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: _busy ? '守岸人生成中…（点右侧按钮打断）' : '和守岸人说话…',
                  hintStyle: const TextStyle(color: cyanFaint, fontSize: 13.5),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _sending || _busy
              ? _stopButton()
              : BouncyPress(
                  scale: 0.88,
                  onTap: _send,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(colors: [Color(0xFF4FD8FF), Color(0xFF2F7BFF)]),
                      boxShadow: [BoxShadow(color: cyan.withValues(alpha: 0.5), blurRadius: 14, offset: const Offset(0, 4))],
                    ),
                    child: const Icon(Icons.arrow_upward_rounded, color: Color(0xFF03101F), size: 22),
                  ),
                ),
        ],
      ),
    );
  }

  /// 生成中 → 打断按钮（复测 #5：从顶栏挪来）。
  Widget _stopButton() {
    return BouncyPress(
      scale: 0.88,
      onTap: _busy ? _interrupt : null,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFFFF5C7A).withValues(alpha: 0.14),
          border: Border.all(color: const Color(0xFFFF5C7A).withValues(alpha: 0.6), width: 1),
        ),
        child: const Icon(Icons.stop_rounded, color: Color(0xFFFF5C7A), size: 24),
      ),
    );
  }

  // ═══════════════ 复测 #5：话题（会话）列表 —— 可滚动 + 收起 + 新建 ═══════════════

  Future<void> _showTopicPicker() async {
    final topics = _topics?.topics ?? const <VcpTopic>[];
    final t = await showModalBottomSheet<VcpTopic>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.62), // 复测修复：超框
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF60A1B33),
            border: Border.all(color: cyan.withValues(alpha: 0.3), width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 头部：新建话题 + 收起（复测补回）
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 4),
                child: Row(
                  children: [
                    const Text('话题列表',
                        style: TextStyle(
                            color: Color(0xFFE8F2FF),
                            fontSize: 14,
                            fontWeight: FontWeight.w700)),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _createTopic();
                      },
                      icon: const Icon(Icons.add_rounded, size: 16, color: Color(0xFF8B7CFF)),
                      label: const Text('新建话题',
                          style: TextStyle(color: Color(0xFF8B7CFF), fontSize: 12.5)),
                    ),
                    IconButton(
                      tooltip: '收起',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.expand_more_rounded, size: 20, color: cyanDim),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0x224FD8FF)),
              // 话题列表可滚动（复测修复：多个会话无法拖动 / 超出框体）
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  itemCount: topics.length,
                  itemBuilder: (ctx, i) {
                    final topic = topics[i];
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        topic.id == _state?.topicId
                            ? Icons.waves_rounded
                            : Icons.circle_outlined,
                        size: 17,
                        color: cyan,
                      ),
                      title: Text(topic.name,
                          style: const TextStyle(
                              color: Color(0xFFE8F2FF), fontSize: 13.5)),
                      trailing: topic.id == _state?.topicId
                          ? const Icon(Icons.check_rounded, size: 15, color: cyan)
                          : null,
                      onTap: () => Navigator.pop(ctx, topic),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (t != null) await _switchTopic(t);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 消息体渲染：TOOL_REQUEST 折叠框 + Markdown（HTML 标签转换）+ 表情包代理
// ═══════════════════════════════════════════════════════════════════════════

class VcpMessageBody extends StatelessWidget {
  const VcpMessageBody({
    super.key,
    required this.content,
    required this.isUser,
    required this.bridge,
  });

  final String content;
  final bool isUser;
  final VcpBridgeClient bridge;

  static const _trS = '<<<[TOOL_REQUEST]>>>';
  static const _trE = '<<<[END_TOOL_REQUEST]>>>';
  static final _nameRe = RegExp('tool_name:\\s*「始([^「]+)「末', multiLine: true);

  /// 复测 #6：HTML 标签 → Markdown（加粗/斜体/划线/代码/换行）。
  static final _htmlRules = [
    (RegExp('<(b|strong)>(.*?)</\\1>', dotAll: true), '**\$2**'),
    (RegExp('<(i|em)>(.*?)</\\1>', dotAll: true), '_\$2_'),
    (RegExp('<(s|strike|del)>(.*?)</\\1>', dotAll: true), '~~\$2~~'),
    (RegExp('<code>(.*?)</code>', dotAll: true), '`\$1`'),
    (RegExp('<br\\s*/?>', caseSensitive: false), '\n'),
  ];

  static String _preprocessHtml(String raw) {
    String sub(String rep, Match m) {
      var r = rep;
      for (var g = 1; g <= m.groupCount; g++) {
        r = r.replaceAll('\$$g', m.group(g) ?? '');
      }
      return r;
    }

    var out = raw;
    for (final (re, rep) in _htmlRules) {
      out = out.replaceAllMapped(re, (m) => sub(rep, m));
    }
    // 其余残留标签剥壳（保留内文，不显示 <>）
    out = out.replaceAllMapped(RegExp('</?[a-zA-Z][^>]{0,80}>'), (m) => '');
    return out;
  }

  /// 表情包/本地图片：`file://` → 桥 `/file?path=` 代理（LOCAL_ALLOWED=VCPChat）。
  Uri? _proxyFor(String src) {
    if (src.startsWith('http://') || src.startsWith('https://')) {
      return Uri.tryParse(src);
    }
    if (src.startsWith('file://')) {
      final base = bridge.baseUrlProvider();
      if (base == null || base.isEmpty) return null;
      final u = Uri.parse(base);
      return Uri(
        scheme: u.scheme.isEmpty ? 'http' : u.scheme,
        host: u.host,
        port: u.port == 0 ? 7777 : u.port,
        path: '/file',
        queryParameters: {'path': src},
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // 复测 #6：按 TOOL_REQUEST 块切分 —— 工具块渲染为折叠卡，其余走 Markdown
    final parts = <_MsgPart>[];
    var rest = content;
    while (true) {
      final s = rest.indexOf(_trS);
      if (s == -1) {
        if (rest.trim().isNotEmpty) parts.add(_MsgPart.text(rest));
        break;
      }
      if (s > 0) parts.add(_MsgPart.text(rest.substring(0, s)));
      final e = rest.indexOf(_trE, s);
      if (e == -1) {
        parts.add(_MsgPart.tool(rest.substring(s), '工具调用'));
        break;
      }
      final block = rest.substring(s, e + _trE.length);
      final names =
          _nameRe.allMatches(block).map((m) => m.group(1)!.trim()).join(' + ');
      parts.add(_MsgPart.tool(block, names.isEmpty ? '工具调用' : names));
      rest = rest.substring(e + _trE.length);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final p in parts)
          p.isTool
              ? VcpToolCard(raw: p.text, title: p.title!)
              : _markdown(context, p.text),
      ],
    );
  }

  Widget _markdown(BuildContext context, String raw) {
    final text = _preprocessHtml(raw);
    return MarkdownBody(
      data: text,
      softLineBreak: true,
      styleSheet: MarkdownStyleSheet(
        p: TextStyle(
          color: isUser ? const Color(0xFFE8F2FF) : const Color(0xFFC9DCF2),
          fontSize: 14.5,
          height: 1.5,
        ),
        h1: const TextStyle(color: Color(0xFFE8F2FF), fontSize: 18, fontWeight: FontWeight.w700),
        h2: const TextStyle(color: Color(0xFFE8F2FF), fontSize: 17, fontWeight: FontWeight.w700),
        h3: const TextStyle(color: Color(0xFFE8F2FF), fontSize: 15.5, fontWeight: FontWeight.w700),
        strong: const TextStyle(color: Color(0xFFE8F2FF), fontWeight: FontWeight.w800),
        em: const TextStyle(color: Color(0xFFE8F2FF), fontStyle: FontStyle.italic),
        del: TextStyle(
            color: const Color(0xFFC9DCF2).withValues(alpha: 0.7),
            decoration: TextDecoration.lineThrough),
        code: TextStyle(
          color: const Color(0xFF9FE8FF),
          fontSize: 13,
          backgroundColor: Colors.white.withValues(alpha: 0.06),
        ),
        codeblockDecoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        blockquoteDecoration: BoxDecoration(
          border: Border(
              left: BorderSide(
                  color: const Color(0xFF4FD8FF).withValues(alpha: 0.5),
                  width: 3)),
          color: Colors.white.withValues(alpha: 0.03),
        ),
        listBullet: TextStyle(
          color: isUser ? const Color(0xFFE8F2FF) : const Color(0xFFC9DCF2),
          fontSize: 14.5,
          height: 1.5,
        ),
      ),
      imageBuilder: (uri, _, alt) {
        final proxied = _proxyFor(uri.toString());
        if (proxied == null) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(alt ?? '[图片]',
                style: TextStyle(
                    color: const Color(0xFFC9DCF2).withValues(alpha: 0.75),
                    fontSize: 12.5)),
          );
        }
        // 表情包贴图（桥 /file 代理）
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              proxied.toString(),
              width: 132,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Text(alt ?? '[表情包加载失败]',
                  style: TextStyle(
                      color: const Color(0xFFC9DCF2).withValues(alpha: 0.7),
                      fontSize: 12)),
            ),
          ),
        );
      },
    );
  }
}

/// 可折叠工具调用卡（复测 #6，legacy `details.tool` 同款交互）。
class VcpToolCard extends StatefulWidget {
  const VcpToolCard({super.key, required this.raw, required this.title});

  final String raw;
  final String title;

  @override
  State<VcpToolCard> createState() => _VcpToolCardState();
}

class _VcpToolCardState extends State<VcpToolCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Colors.black.withValues(alpha: 0.22),
        border: Border.all(
            color: const Color(0xFF4FD8FF).withValues(alpha: 0.35), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.build_rounded, size: 14, color: Color(0xFF4FD8FF)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('🔧 ${widget.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Color(0xFF4FD8FF),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600)),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(Icons.expand_more_rounded,
                        size: 16, color: Color(0xFF8CA6C9)),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            crossFadeState:
                _open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 240),
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: SingleChildScrollView(
                child: Text(
                  widget.raw.trim(),
                  style: const TextStyle(
                      color: Color(0xFF8CA6C9), fontSize: 11, height: 1.5),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MsgPart {
  const _MsgPart.text(this.text) : isTool = false, title = null;
  const _MsgPart.tool(this.text, this.title) : isTool = true;

  final String text;
  final bool isTool;
  final String? title;
}

// ═══════════════════════════════════════════════════════════════════════════
// 复测 #7：深海动态背景 —— 纵向数据流 + 上升微粒 + 底部波线浪花（30fps 节流）
// ═══════════════════════════════════════════════════════════════════════════

class VcpAmbient extends StatefulWidget {
  const VcpAmbient({super.key});

  @override
  State<VcpAmbient> createState() => _VcpAmbientState();
}

class _VcpAmbientState extends State<VcpAmbient> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final ChangeNotifier _frame = ChangeNotifier();
  double _t = 0;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    if (elapsed - _last < const Duration(milliseconds: 33)) return;
    _t += (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    _frame.notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _VcpAmbientPainter(_t, repaint: _frame));
  }
}

class _VcpAmbientPainter extends CustomPainter {
  _VcpAmbientPainter(this.t, {Listenable? repaint}) : super(repaint: repaint);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    const cyan = Color(0xFF4FD8FF);

    // 1. 纵向数据流（6 条竖向流动光带）
    for (var i = 0; i < 6; i++) {
      final x = w * (0.08 + 0.16 * i) + math.sin(t * 0.4 + i * 2.1) * 8;
      final speed = 0.05 + (i % 3) * 0.02;
      final p = (t * speed + i * 0.31) % 1.0;
      final seg = h * 0.16;
      final y = h * (1.15 - p * 1.3);
      canvas.drawLine(
          Offset(x, y),
          Offset(x, y + seg),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                cyan.withValues(alpha: 0),
                cyan.withValues(alpha: 0.14),
                cyan.withValues(alpha: 0),
              ],
            ).createShader(Rect.fromLTWH(x - 1, y, 2, seg))
            ..strokeWidth = 1.4);
    }

    // 2. 上升微粒（星尘）
    for (var i = 0; i < 26; i++) {
      final seed = (i * 0.6180339887) % 1.0;
      final speed = 0.02 + (i % 5) * 0.005;
      final p = (t * speed + seed) % 1.0;
      final px = w * (((i * 0.37 + 0.11) % 1.0)) + math.sin(t * 0.5 + i) * 12;
      final py = h * (1.05 - p * 1.1);
      final a = math.sin(p * math.pi) * 0.4;
      canvas.drawCircle(
          Offset(px, py),
          0.8 + (i % 4) * 0.5,
          Paint()
            ..color = (i.isEven ? cyan : Colors.white).withValues(alpha: a));
    }

    // 3. 底部两道波线 + 浪尖泡沫
    for (var j = 0; j < 2; j++) {
      final base = h * (0.965 - j * 0.03);
      final amp = h * 0.012;
      final path = Path();
      const steps = 44;
      Offset at(double u) => Offset(
          u * w, base + math.sin(u * 6 * math.pi + t * 1.1 + j * 1.7) * amp);
      path.moveTo(at(0).dx, at(0).dy);
      for (var s = 1; s <= steps; s++) {
        final p = at(s / steps);
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 - j * 0.4
            ..color = cyan.withValues(alpha: 0.30 - j * 0.12));
      for (var s = 0; s <= steps; s += 4) {
        final u = s / steps;
        final p = at(u);
        final crest = math.sin(u * 6 * math.pi + t * 1.1 + j * 1.7);
        if (crest > 0.86) {
          canvas.drawCircle(
              p,
              1.3 * (crest - 0.8) * 6,
              Paint()
                ..color = Colors.white.withValues(alpha: 0.5 * (crest - 0.8) * 5));
        }
      }
    }
  }

  @override
  bool shouldRepaint(_VcpAmbientPainter old) => true;
}

/// 浪花分隔条 painter（输入栏上缘；30fps 随 VcpAmbient 同源时钟刷新由帧回调驱动）。
class _WaveDividerPainter extends CustomPainter {
  _WaveDividerPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final path = Path();
    const steps = 40;
    Offset at(double u) => Offset(u * size.width,
        size.height * 0.5 + math.sin(u * 8 * math.pi + t * 1.6) * size.height * 0.28);
    path.moveTo(at(0).dx, at(0).dy);
    for (var s = 1; s <= steps; s++) {
      final p = at(s / steps);
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color.withValues(alpha: 0.22));
  }

  @override
  bool shouldRepaint(_WaveDividerPainter old) => false; // 随整页帧刷新即可
}

extension _FirstOr<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
