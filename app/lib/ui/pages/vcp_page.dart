import 'dart:async';

import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../../theme/glass.dart';
import '../../theme/ocean_tokens.dart';
import '../../theme/wave_backdrop.dart';
import '../../vcp/vcp_bridge_client.dart';
import '../widgets/glm_gauge.dart';

/// VCP 交流页 —— 守岸人本体对话（legacy WebView 壳的 Flutter 化）。
///
/// 数据面：黑海岸桥 /api/state /api/topics /api/send /api/interrupt
/// /api/events(SSE)。话题切换/新建对齐 legacy「跨话题通知」的话题体系；
/// 生成中（busy）时禁发并提供打断；GLM 油表常驻顶部。
class VcpPage extends StatefulWidget {
  const VcpPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<VcpPage> createState() => _VcpPageState();
}

class _VcpPageState extends State<VcpPage> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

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
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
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

  /// 前台 SSE：history 事件带全量消息（legacy 双管道的前台半边）。
  void _listenSse() {
    _sseSub?.cancel();
    _sseSub = _bridge.connectEvents().listen((e) {
      if (_disposed) return;
      switch (e.event) {
        case 'history':
          final j = e.json;
          final msgs = j?['messages'];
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
          // 非当前话题的动态由原生通知管道负责；前台只需刷新状态行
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
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _busy || _sending) return;
    setState(() {
      _sending = true;
      _inputCtrl.clear();
    });
    try {
      await _bridge.send(text);
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '发送失败：$e';
          _inputCtrl.text = text; // 失败回填，不丢输入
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
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('创建')),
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
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.animateTo(
        _scrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topicName =
        _topics?.topics.where((t) => t.id == _state?.topicId).firstOrNull?.name ??
            _state?.topicId ??
            '…';
    return WaveBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          flexibleSpace: const GlassChrome(),
          backgroundColor: Colors.transparent,
          title: GestureDetector(
            onTap: _showTopicPicker,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.forum_outlined, size: 18, color: theme.oceanAccent),
                const SizedBox(width: 6),
                Text('守岸人 · $topicName',
                    style: theme.textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis),
                Icon(Icons.expand_more,
                    size: 18, color: theme.oceanInkSub),
              ],
            ),
          ),
          actions: [
            if (_busy)
              IconButton(
                tooltip: '打断生成',
                icon: const Icon(Icons.stop_circle_outlined,
                    color: OceanTokens.stateBroken),
                onPressed: _interrupt,
              )
            else
              IconButton(
                tooltip: '重发最后一次',
                icon: const Icon(Icons.replay),
                onPressed: () async {
                  try {
                    await _bridge.regenerate();
                  } catch (e) {
                    if (mounted) setState(() => _error = '重发失败：$e');
                  }
                },
              ),
            IconButton(
              tooltip: '刷新状态/油表',
              icon: const Icon(Icons.refresh, size: 22),
              onPressed: () {
                _refreshAll();
                _loadUsage(force: true);
              },
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: GlassCard(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        Icon(Icons.warning_amber_outlined,
                            size: 16, color: theme.colorScheme.error),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(_error!,
                              style: theme.textTheme.labelSmall
                                  ?.copyWith(color: theme.colorScheme.error)),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_usage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                  child: GlassCard(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    child: GlmGauge(usage: _usage!, compact: true),
                  ),
                )
              else if (_usageError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                  child: Text(_usageError!,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: theme.oceanInkSub)),
                ),
              Expanded(
                child: _messages.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.waves,
                                size: 44, color: theme.oceanInkSub),
                            const SizedBox(height: 10),
                            Text('连接守岸人中…（等待桥 history 事件）',
                                style: theme.textTheme.bodyMedium),
                          ],
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollCtrl,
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
    final theme = Theme.of(context);
    final isUser = m.isUser;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.86),
        decoration: BoxDecoration(
          color: isUser
              ? theme.oceanAccent.withValues(alpha: 0.16)
              : Colors.white.withValues(
                  alpha: theme.brightness == Brightness.light ? 0.62 : 0.05),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isUser ? 16 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 16),
          ),
          border: Border.all(
            color: theme.oceanInkSub.withValues(alpha: 0.12),
            width: 0.5,
          ),
        ),
        child: SelectableText(
          m.content,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.oceanInk),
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
            child: TextField(
              controller: _inputCtrl,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              enabled: !_busy,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                hintText: _busy ? '守岸人生成中…（可点右上角打断）' : '和守岸人说话…',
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
                          width: 20, height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))))
              : _SendButton(onTap: _send),
        ],
      ),
    );
  }

  Future<void> _showTopicPicker() async {
    final topics = _topics?.topics ?? const <VcpTopic>[];
    final theme = Theme.of(context);
    final t = await showModalBottomSheet<VcpTopic>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: GlassCard(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final topic in topics)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      topic.id == _state?.topicId
                          ? Icons.waves
                          : Icons.circle_outlined,
                      size: 18,
                      color: theme.oceanAccent,
                    ),
                    title: Text(topic.name, style: theme.textTheme.bodyMedium),
                    onTap: () => Navigator.pop(ctx, topic),
                  ),
                const Divider(height: 1),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.add, size: 18),
                  title: Text('新建话题', style: theme.textTheme.bodyMedium),
                  onTap: () {
                    Navigator.pop(ctx);
                    _createTopic();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (t != null) await _switchTopic(t);
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.oceanAccent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: const SizedBox(
          width: 44,
          height: 44,
          child: Icon(Icons.arrow_upward, color: Colors.white),
        ),
      ),
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
