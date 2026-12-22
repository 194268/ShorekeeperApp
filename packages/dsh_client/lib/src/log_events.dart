/// 会话日志事件模型 → 对话转录（UI 渲染单元）。
///
/// 事件类型来自 2026-12-20 活体 `session/page` 抓取（27 种，见
/// docs/phase0/13-dsh-endpoint-catalog.md §4）：`user/message` `assistant/message`
/// （content 块 text/reasoning/tool-call，带 usage 与 stream 分片）`tool/call`
/// `tool/result` `turn/start|end` `step/start|end` `job/registered|settled`
/// `llm/retry*` `compaction/*` `agent/inbox/spliced` `session/title`
/// `model/selection` `request/context` 等。未知类型不丢弃，进 [DshTranscript.unknown]。
library;

class DshLogEvent {
  const DshLogEvent(this.type, this.seq, this.time, this.data);

  factory DshLogEvent.fromMap(Map<String, dynamic> m) => DshLogEvent(
        m['type']?.toString() ?? '',
        _int(m['seq']) ?? 0,
        _int(m['time']),
        m['data'] is Map<String, dynamic> ? m['data'] as Map<String, dynamic> : const {},
      );

  final String type;
  final int seq;
  final int? time;
  final Map<String, dynamic> data;

  static const knownTypes = {
    'user/message', 'assistant/message', 'tool/call', 'tool/result',
    'turn/start', 'turn/end', 'step/start', 'step/end',
    'job/registered', 'job/settled', 'assistant/attempt',
    'llm/retry', 'llm/retry-started', 'workspace/changes',
    'agent/inbox/spliced', 'compaction/start', 'compaction/summary', 'compaction/end',
    'compaction/prune', 'request/header', 'request/context', 'model/selection',
    'session/title', 'session/end-seed', 'system/message', 'developer/message',
    'permission/preset', 'sandbox/mode',
  };
}

/// 转录条目。
sealed class DshItem {
  const DshItem(this.seq);
  final int seq;
}

class DshUserMessage extends DshItem {
  const DshUserMessage(super.seq, {required this.text, required this.id, this.attachments = const [], this.source});
  final String text;
  final String id;
  final List<Map<String, dynamic>> attachments;
  final String? source;
}

/// 复测 #7：非用户输入的「唤醒消息」——定时任务/后台任务/GitHub 事件等。
///
/// 引擎 ground truth（web 包 `message.trigger.*` locale 表 + turnTriggerDetails
/// switch）：这些消息的 `source.kind` ∈ 触发族，web 端渲染为**默认收起的
/// TurnTriggerNodeView 折叠卡**（标题=触发类型 + 时间，展开看原文），
/// 绝不渲染成用户气泡。这里按同一规则投影。
class DshTriggerNote extends DshItem {
  const DshTriggerNote(
    super.seq, {
    required this.kind,
    required this.text,
    required this.time,
  });

  /// 触发族 source.kind（schedule / tool-jobs / agent-message / …）
  final String kind;
  final String text;
  final int? time;

  /// 中文标题（对齐 web locale 表）。
  String get label => switch (kind) {
        'schedule' => '自动化任务',
        'tool-jobs' => '后台任务状态更新',
        'agent-message' => '收到任务消息',
        'team-message' => '收到团队消息',
        'subagent-settled' => '子任务状态更新',
        'webhook' => '收到外部事件',
        'goal' => '继续执行目标',
        'cordis-host-runner' => '插件状态更新',
        _ => '自动触发',
      };

  /// 触发族 source.kind 全集。
  static const kinds = {
    'schedule', 'tool-jobs', 'agent-message', 'team-message',
    'subagent-settled', 'webhook', 'goal', 'cordis-host-runner',
  };
}

class DshAssistantMessage extends DshItem {
  const DshAssistantMessage(
    super.seq, {
    required this.id,
    required this.text,
    required this.reasoning,
    this.model,
    this.provider,
    this.usage = const {},
    this.messageId,
  });
  final String id;
  final String text;
  final String reasoning;
  final String? model;
  final String? provider;

  /// {inputTokens, outputTokens, totalTokens, cacheReadTokens}
  final Map<String, dynamic> usage;

  /// data.message.id（反馈 messageFeedback/put 用）。
  final String? messageId;
}

enum DshToolStatus { running, done, error }

class DshToolActivity extends DshItem {
  const DshToolActivity(
    super.seq, {
    required this.callId,
    required this.name,
    this.arguments = '',
    this.result,
    this.isError = false,
    this.status = DshToolStatus.running,
    this.turn,
    this.step,
  });

  final String callId;
  final String name;
  final String arguments;
  final String? result;
  final bool isError;
  final DshToolStatus status;
  final int? turn;
  final int? step;
}

class DshJobNote extends DshItem {
  const DshJobNote(
    super.seq, {
    required this.jobId,
    required this.kind,
    required this.label,
    this.status = 'running',
    this.cause,
    this.detail,
  });
  final String jobId;
  final String kind;
  final String label;
  final String status;
  final String? cause;
  final String? detail;
}

enum DshMarkerKind { turnStart, turnEnd, compaction, retry, title, model, context, seed }

class DshMarker extends DshItem {
  const DshMarker(super.seq, {required this.kind, this.label, this.detail});
  final DshMarkerKind kind;
  final String? label;
  final String? detail;
}

/// 转录结果。
class DshTranscript {
  DshTranscript({required this.items, required this.unknown, this.title, this.model, this.contextWindow});

  final List<DshItem> items;
  final List<String> unknown;
  final String? title;
  final String? model;
  final int? contextWindow;

  /// 仅消息与工具（UI 正文流）。
  Iterable<DshItem> get visible => items.where((i) => i is! DshMarker || i.kind == DshMarkerKind.compaction);
}

/// 事件（按 seq 升序）→ 转录。纯函数，可增量（传入新事件并给定起始游标）。
DshTranscript buildTranscript(Iterable<DshLogEvent> events) {
  final items = <DshItem>[];
  final calls = <String, DshToolActivity>{};
  final jobs = <String, int>{};
  final unknown = <String>{};
  String? title;
  String? model;
  int? contextWindow;

  final sorted = events.toList()..sort((a, b) => a.seq.compareTo(b.seq));
  for (final e in sorted) {
    final d = e.data;
    switch (e.type) {
      case 'user/message':
        final content = d['content'];
        final text = StringBuffer();
        final attachments = <Map<String, dynamic>>[];
        if (content is List) {
          for (final b in content) {
            if (b is! Map<String, dynamic>) continue;
            if (b['type'] == 'text') {
              text.write(b['text']?.toString() ?? '');
            } else {
              attachments.add(b);
            }
          }
        }
        final sourceKind =
            (d['source'] as Map<String, dynamic>?)?['kind']?.toString();
        // 复测 #7：触发族消息 → 可折叠触发卡（非用户气泡）
        if (sourceKind != null && DshTriggerNote.kinds.contains(sourceKind)) {
          items.add(DshTriggerNote(e.seq,
              kind: sourceKind, text: text.toString(), time: e.time));
          break;
        }
        items.add(DshUserMessage(e.seq,
            text: text.toString(),
            id: d['id']?.toString() ?? '',
            attachments: attachments,
            source: sourceKind));
      case 'assistant/message':
        final msg = d['message'] as Map<String, dynamic>?;
        final content = msg?['content'];
        final text = StringBuffer();
        final reasoning = StringBuffer();
        if (content is List) {
          for (final b in content) {
            if (b is! Map<String, dynamic>) continue;
            switch (b['type']) {
              case 'text':
                text.write(b['text']?.toString() ?? '');
              case 'reasoning':
                reasoning.write(b['text']?.toString() ?? '');
              case 'tool-call':
                final id = b['id']?.toString() ?? '';
                if (id.isNotEmpty && !calls.containsKey(id)) {
                  final act = DshToolActivity(e.seq,
                      callId: id,
                      name: b['name']?.toString() ?? 'tool',
                      arguments: b['arguments']?.toString() ?? '',
                      turn: _int(d['turn']),
                      step: _int(d['step']));
                  calls[id] = act;
                  items.add(act);
                }
            }
          }
        }
        final source = msg?['source'] as Map<String, dynamic>?;
        final usage = d['usage'];
        items.add(DshAssistantMessage(e.seq,
            id: msg?['id']?.toString() ?? '',
            text: text.toString(),
            reasoning: reasoning.toString(),
            model: source?['model']?.toString(),
            provider: source?['provider']?.toString(),
            usage: usage is Map<String, dynamic> ? usage : const {},
            messageId: msg?['id']?.toString()));
      case 'tool/call':
        final callId = d['callId']?.toString() ?? '';
        if (callId.isEmpty) break;
        if (!calls.containsKey(callId)) {
          final act = DshToolActivity(e.seq,
              callId: callId,
              name: d['name']?.toString() ?? 'tool',
              arguments: d['arguments']?.toString() ?? '',
              turn: _int(d['turn']),
              step: _int(d['step']));
          calls[callId] = act;
          items.add(act);
        }
      case 'tool/result':
        final msg = d['message'] as Map<String, dynamic>?;
        final callId = msg?['toolCallId']?.toString() ?? '';
        final text = StringBuffer();
        final content = msg?['content'];
        if (content is List) {
          for (final b in content) {
            if (b is Map<String, dynamic> && b['type'] == 'text') {
              text.write(b['text']?.toString() ?? '');
            }
          }
        }
        final isError = msg?['isError'] == true;
        var idx = -1;
        if (callId.isNotEmpty) {
          idx = items.indexWhere((i) => i is DshToolActivity && i.callId == callId);
        }
        if (idx >= 0) {
          final old = items[idx] as DshToolActivity;
          items[idx] = DshToolActivity(old.seq,
              callId: old.callId,
              name: old.name,
              arguments: old.arguments,
              result: text.toString(),
              isError: isError,
              status: isError ? DshToolStatus.error : DshToolStatus.done,
              turn: old.turn,
              step: old.step);
        } else if (callId.isNotEmpty) {
          items.add(DshToolActivity(e.seq,
              callId: callId,
              name: '(tool)',
              result: text.toString(),
              isError: isError,
              status: isError ? DshToolStatus.error : DshToolStatus.done));
        }
      case 'job/registered':
        final jobId = d['jobId']?.toString() ?? '';
        jobs[jobId] = items.length;
        items.add(DshJobNote(e.seq,
            jobId: jobId,
            kind: d['kind']?.toString() ?? '',
            label: d['label']?.toString() ?? ''));
      case 'job/settled':
        final jobId = d['jobId']?.toString() ?? '';
        final idx = jobs[jobId];
        if (idx != null && idx < items.length && items[idx] is DshJobNote) {
          final old = items[idx] as DshJobNote;
          items[idx] = DshJobNote(old.seq,
              jobId: old.jobId,
              kind: old.kind,
              label: old.label,
              status: d['status']?.toString() ?? 'settled',
              cause: d['cause']?.toString(),
              detail: d['detail']?.toString());
        } else {
          items.add(DshJobNote(e.seq,
              jobId: jobId,
              kind: d['kind']?.toString() ?? '',
              label: d['label']?.toString() ?? '',
              status: d['status']?.toString() ?? 'settled',
              cause: d['cause']?.toString(),
              detail: d['detail']?.toString()));
        }
      case 'turn/start':
        items.add(DshMarker(e.seq, kind: DshMarkerKind.turnStart, label: d['turn']?.toString()));
      case 'turn/end':
        items.add(DshMarker(e.seq, kind: DshMarkerKind.turnEnd, label: d['turn']?.toString(), detail: (d['reason'] as Map<String, dynamic>?)?['kind']?.toString()));
      case 'compaction/summary':
        items.add(DshMarker(e.seq, kind: DshMarkerKind.compaction, label: '上下文已压缩'));
      case 'llm/retry':
        items.add(DshMarker(e.seq, kind: DshMarkerKind.retry, label: '重试 ${d['retry']}/${d['maxRetimes'] ?? d['maxRetries'] ?? '?'}'));
      case 'session/title':
        title = d['title']?.toString() ?? title;
        items.add(DshMarker(e.seq, kind: DshMarkerKind.title, label: title));
      case 'model/selection':
        model = d['model']?.toString();
        items.add(DshMarker(e.seq, kind: DshMarkerKind.model, label: '${d['provider']} · ${model}'));
      case 'request/context':
        contextWindow = _int(d['contextWindow']);
        model = d['model']?.toString() ?? model;
        break;
      case 'session/end-seed':
        items.add(DshMarker(e.seq, kind: DshMarkerKind.seed));
      default:
        if (!DshLogEvent.knownTypes.contains(e.type)) unknown.add(e.type);
    }
  }
  return DshTranscript(items: items, unknown: unknown.toList(), title: title, model: model, contextWindow: contextWindow);
}

int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
