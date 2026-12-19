import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../../state/app_controller.dart';
import '../../theme/glass.dart';
import '../../theme/wave_backdrop.dart';
import '../widgets/approval_card.dart';

/// 对话页 —— 历史回放 + 统一事件流实时渲染 + 底部悬浮胶囊输入。
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.controller, required this.session});

  final AppController controller;
  final AgentSessionSummary session;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final List<_ChatLine> _lines = [];
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  StreamSubscription<AgentEvent>? _sub;
  bool _historyLoading = true;
  bool _busy = false;
  final List<ApprovalRequestEvent> _pendingApprovals = [];

  @override
  void initState() {
    super.initState();
    _load();
    _sub = widget.controller.registry.events.listen(_onEvent);
    widget.controller.adapterFor(widget.session.platform)?.openSession(widget.session.sessionId);
  }

  Future<void> _load() async {
    final adapter = widget.controller.adapterFor(widget.session.platform);
    if (adapter == null) {
      setState(() => _historyLoading = false);
      return;
    }
    try {
      final turns = await adapter.history(widget.session.sessionId);
      for (final t in turns) {
        if (t.prompt.isNotEmpty) _lines.add(_ChatLine(role: 'user', text: t.prompt));
        if (t.response.isNotEmpty) _lines.add(_ChatLine(role: 'assistant', text: t.response));
      }
    } catch (_) {
      // 历史读取失败不阻塞实时流
    }
    if (mounted) {
      setState(() => _historyLoading = false);
      _scrollBottom();
    }
  }

  void _onEvent(AgentEvent e) {
    if (e.sessionId != widget.session.sessionId) return;
    switch (e) {
      case TextDelta():
        setState(() => _lines.add(_ChatLine(role: 'assistant', text: e.delta)));
        _scrollBottom();
      case ThinkingDelta():
        setState(() => _lines.add(_ChatLine(role: 'thinking', text: e.delta)));
        _scrollBottom();
      case ApprovalRequestEvent():
        setState(() {
          _pendingApprovals.add(e);
        });
      case SessionStateEvent():
      case ToolCallEvent():
      case UsageEvent():
      case QuestionRequestEvent():
      case AgentErrorEvent():
        break;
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

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _lines.add(_ChatLine(role: 'user', text: text));
      _inputCtrl.clear();
    });
    _scrollBottom();
    try {
      await widget.controller
          .adapterFor(widget.session.platform)
          ?.sendMessage(widget.session.sessionId, text);
    } catch (e) {
      if (mounted) {
        setState(() => _lines.add(_ChatLine(role: 'error', text: '发送失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _interrupt() async {
    await widget.controller
        .adapterFor(widget.session.platform)
        ?.interrupt(widget.session.sessionId);
  }

  @override
  void dispose() {
    _sub?.cancel();
    widget.controller.adapterFor(widget.session.platform)?.closeSession(widget.session.sessionId);
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.platformAccent(widget.session.platform);
    return WaveBackdrop(
      tint: accent, // 平台色调：同一海浪体系内的区分
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          flexibleSpace: const GlassChrome(),
          backgroundColor: Colors.transparent,
          title: Text(
            widget.session.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium,
          ),
          actions: [
            if (widget.session.platform == AgentPlatform.zcode)
              _ModelSwitcher(controller: widget.controller, sessionId: widget.session.sessionId),
            IconButton(
              tooltip: '打断',
              icon: const Icon(Icons.stop_circle_outlined),
              onPressed: _interrupt,
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              // 平台渐变细线 —— 数据流动暗示（平台色→透明）
              Container(
                height: 2,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    accent.withValues(alpha: 0.65),
                    accent.withValues(alpha: 0.0),
                  ]),
                ),
              ),
              Expanded(
                child: _historyLoading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        itemCount: _lines.length,
                        itemBuilder: (context, i) => _bubble(context, _lines[i]),
                      ),
              ),
              // 审批卡片（海浪纹理顶部装饰条）
              for (final a in _pendingApprovals)
                ApprovalCard(
                  request: a,
                  onDecide: (opt) async {
                    await widget.controller
                        .adapterFor(widget.session.platform)
                        ?.respondApproval(a.requestId, opt);
                    setState(() => _pendingApprovals.remove(a));
                  },
                ),
              _inputBar(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(BuildContext context, _ChatLine line) {
    final theme = Theme.of(context);
    final isUser = line.role == 'user';
    final isError = line.role == 'error';
    final isThinking = line.role == 'thinking';
    final align = isUser ? Alignment.centerRight : Alignment.centerLeft;
    final color = isError
        ? theme.colorScheme.error.withValues(alpha: 0.12)
        : isThinking
            ? theme.oceanAccent2.withValues(alpha: 0.10)
            : isUser
                ? theme.oceanAccent.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: theme.brightness == Brightness.light ? 0.62 : 0.05);
    return Align(
      alignment: align,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.86),
        decoration: BoxDecoration(
          color: color,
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
          line.text,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: isUser || isError
                ? (isError ? theme.colorScheme.error : theme.oceanInk)
                : theme.oceanInk,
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
            child: TextField(
              controller: _inputCtrl,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              decoration: const InputDecoration(hintText: '发消息给 Agent…'),
            ),
          ),
          const SizedBox(width: 8),
          _busy
              ? const SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(child: SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))))
              : _SendButton(onTap: _send),
        ],
      ),
    );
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

class _ChatLine {
  _ChatLine({required this.role, required this.text});
  final String role;
  final String text;
}

/// 模型/思考等级切换（ZCode：switchModelConfig 三字段必填，
/// thought 取 config.thoughtLevels；docs/phase0/08 §11/§20）。
class _ModelSwitcher extends StatelessWidget {
  const _ModelSwitcher({required this.controller, required this.sessionId});

  final AppController controller;
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final zcode = controller.zcode;
    return AnimatedBuilder(
      animation: zcode,
      builder: (context, _) {
        final cfg = zcode.sessionConfig(sessionId);
        final label = cfg == null
            ? '模型'
            : '${cfg['model'] ?? '?'} · ${cfg['thought'] ?? '?'}';
        return TextButton(
          onPressed: () => _pick(context, cfg),
          child: Text(label,
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.oceanAccent)),
        );
      },
    );
  }

  Future<void> _pick(BuildContext context, Map<String, dynamic>? cfg) async {
    final thoughtLevels = (cfg?['thoughtLevels'] as List?)
            ?.map((e) => e.toString())
            .toList() ??
        ['off', 'low', 'high'];
    final sel = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) {
        String model = cfg?['model']?.toString() ?? '';
        String thought = cfg?['thought']?.toString() ?? thoughtLevels.first;
        return StatefulBuilder(
          builder: (ctx, setState) => AlertDialog(
            title: const Text('模型 / 思考等级'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: TextEditingController(text: model),
                  decoration: const InputDecoration(
                      labelText: 'model（如 glm-5.3）'),
                  onChanged: (v) => model = v.trim(),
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
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, (model, thought)),
                  child: const Text('切换')),
            ],
          ),
        );
      },
    );
    if (sel == null || sel.$1.isEmpty) return;
    try {
      await controller.zcode.switchModel(sessionId,
          model: sel.$1, thought: sel.$2);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已切换：${sel.$1} · ${sel.$2}')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('切换失败：$e')));
      }
    }
  }
}
