import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/effects.dart';
import '../../design/tech_theme.dart';
import '../../state/app_controller.dart';
import '../../vcp/vcp_bridge_client.dart';
import '../mascots.dart';
import '../portal_button.dart';
import '../widgets/glm_gauge.dart';

/// 守岸人 · VCP 交流 —— 按「最初始只有 VCP 时」的视觉还原。
///
/// 色板取自 ShorekeeperWeb/public/index.html：深海蓝 `#03101f` 底 + 青
/// `#4fd8ff` 光。数据面沿用 legacy 桥 API（/api/state /topics /send
/// /interrupt /events SSE + /api/usage 油表），话题切换/新建、打断/重发、
/// SSE 退避重连全部保留。
class VcpShell extends StatefulWidget {
  const VcpShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<VcpShell> createState() => _VcpShellState();
}

class _VcpShellState extends State<VcpShell> {
  static const Color deep = Color(0xFF03101F); // 深海蓝底
  static const Color cyan = Color(0xFF4FD8FF); // 青光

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
    } catch (e) {
      if (mounted) setState(() => _error = '重发失败：$e');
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
                                      style: const TextStyle(color: Color(0xFF8CA6C9), fontSize: 11)),
                                ),
                                const Icon(Icons.expand_more, size: 13, color: Color(0xFF8CA6C9)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_busy)
                      IconButton(
                        tooltip: '打断生成',
                        icon: const Icon(Icons.stop_circle_outlined, color: Color(0xFFFF5C7A)),
                        onPressed: _interrupt,
                      )
                    else
                      IconButton(
                        tooltip: '重发最后一次',
                        icon: const Icon(Icons.replay_rounded, color: cyan),
                        onPressed: _regen,
                      ),
                    IconButton(
                      tooltip: '刷新状态/油表',
                      icon: const Icon(Icons.refresh_rounded, size: 21, color: Color(0xFF8CA6C9)),
                      onPressed: () {
                        _refreshAll();
                        _loadUsage(force: true);
                      },
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
          ),
        ),
        body: SafeArea(
          child: Column(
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
                  child: GlmGauge(usage: _usage!, compact: true),
                )
              else if (_usageError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Text(_usageError!,
                      style: const TextStyle(color: Color(0xFF8CA6C9), fontSize: 11.5)),
                ),
              Expanded(
                child: _messages.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox.square(
                              dimension: 90,
                              child: MascotView(mascot: Mascot.whale, size: 90,
                                  primary: cyan, accent: const Color(0xFF8B7CFF)),
                            ),
                            const SizedBox(height: 8),
                            Text('连接守岸人中…（等待桥 history 事件）',
                                style: TextStyle(color: cyan.withValues(alpha: 0.75), fontSize: 12.5)),
                          ],
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        itemCount: _messages.length,
                        itemBuilder: (context, i) => _bubble(context, _messages[i]),
                      ),
              ),
              _inputBar(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(BuildContext context, VcpMessage m) {
    final isUser = m.isUser;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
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
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(isUser ? 16 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 16),
          ),
          border: Border.all(
            color: isUser ? cyan.withValues(alpha: 0.5) : Colors.white.withValues(alpha: 0.1),
            width: 0.7,
          ),
        ),
        child: SelectableText(
          m.content,
          style: TextStyle(
            color: isUser ? const Color(0xFFE8F2FF) : const Color(0xFFC9DCF2),
            fontSize: 14.5,
            height: 1.5,
          ),
        ),
      ),
    );
  }

  Widget _inputBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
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
                  hintText: _busy ? '守岸人生成中…（可点右上角打断）' : '和守岸人说话…',
                  hintStyle: const TextStyle(color: Color(0xFF4F6688), fontSize: 13.5),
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
              ? const SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                      child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF4FD8FF)))),
                )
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

  Future<void> _showTopicPicker() async {
    final topics = _topics?.topics ?? const <VcpTopic>[];
    final t = await showModalBottomSheet<VcpTopic>(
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
              for (final topic in topics)
                ListTile(
                  dense: true,
                  leading: Icon(
                    topic.id == _state?.topicId ? Icons.waves_rounded : Icons.circle_outlined,
                    size: 17,
                    color: cyan,
                  ),
                  title: Text(topic.name,
                      style: const TextStyle(color: Color(0xFFE8F2FF), fontSize: 13.5)),
                  onTap: () => Navigator.pop(ctx, topic),
                ),
              const Divider(height: 1, color: Color(0x224FD8FF)),
              ListTile(
                dense: true,
                leading: const Icon(Icons.add_rounded, size: 17, color: Color(0xFF8B7CFF)),
                title: const Text('新建话题',
                    style: TextStyle(color: Color(0xFFE8F2FF), fontSize: 13.5)),
                onTap: () {
                  Navigator.pop(ctx);
                  _createTopic();
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (t != null) await _switchTopic(t);
  }
}

extension _FirstOr<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
