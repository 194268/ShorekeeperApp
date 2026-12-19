import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:zcode_client/zcode_client.dart';

/// ZCode Conversation V4 会话状态机 —— snapshot/deltas 应用 + 统一事件投影。
///
/// 行模型（docs/phase0/08 §6/§7/§8）：rows 以 rowId 为键维护；
/// `row.delta` 只做字符串 append（path ∈ text/inputText/output.text/summaryText）；
/// 未知 kind/op 记录不崩溃（unreadable 兜底）。
class ZcodeV4SessionState {
  ZcodeV4SessionState(this.sessionId, this._emit, this._log);

  final String sessionId;
  final void Function(AgentEvent) _emit;
  final void Function(String) _log;

  final Map<int, V4Row> _rows = {};
  String? subscriptionId;
  String? logEpoch;
  int lastSeq = 0;
  int revision = 0;
  String? pendingSubscriptionTopic;

  /// 最近一次 snapshot 的 config（provider/model/thought/thoughtLevels）。
  Map<String, dynamic>? config;
  Map<String, dynamic>? control;

  /// 最近 pendingInteractions（open 状态的审批/提问）。
  List<V4Interaction> pendingInteractions = [];

  /// 队列（消息排队面板数据源）。
  Map<String, dynamic>? queue;

  /// 后台任务。
  List<Map<String, dynamic>> backgroundWorks = [];

  /// 子智能体（只读入口）。
  Map<String, dynamic>? subagents;

  List<V4Row> get rows => _rows.values.toList(growable: false);
  V4Row? rowById(int id) => _rows[id];
  int get totalRows => _rows.length;

  DateTime _lastFrameAt = DateTime.now();
  DateTime get lastFrameAt => _lastFrameAt;

  // ---- 帧入口 ----

  /// 应用一帧 topic 帧（已过 wire 组装）。
  void applyTopicFrame(V4TopicFrame frame) {
    _lastFrameAt = DateTime.now();
    subscriptionId = frame.subscriptionId;
    lastSeq = frame.toSeq;
    if (frame.isSnapshot) {
      final s = frame.snapshot;
      if (s != null) _applySnapshot(V4Snapshot(s));
    } else if (frame.isDeltas) {
      for (final d in frame.deltas) {
        _applyDelta(V4Delta(d));
      }
    }
  }

  // ---- snapshot ----

  void _applySnapshot(V4Snapshot s) {
    _rows.clear();
    for (final r in s.rowsWindow) {
      _rows[r.rowId] = r;
    }
    revision = s.revision;
    logEpoch = s.logEpoch;
    config = s.config;
    control = s.control;
    queue = s.queue;
    backgroundWorks = s.backgroundWorks;
    subagents = s.subagents;
    pendingInteractions = [
      for (final i in s.pendingInteractions) V4Interaction(i),
    ];
    // 快照行 → 事件（增量式 UI：整段下发即 TextDelta 语义）
    for (final r in s.rowsWindow) {
      _emitRow(r, snapshotReplay: true);
    }
    _emitInteractions();
    _emitPhaseStatus(s);
  }

  void _emitPhaseStatus(V4Snapshot s) {
    final phase = s.control?['phase']?.toString() ?? '';
    _emit(SessionStateEvent(sessionId, status: _statusOfPhase(phase),
        lastActiveAt: DateTime.now()));
  }

  // ---- deltas ----

  void _applyDelta(V4Delta d) {
    switch (d.op) {
      case V4DeltaOp.rowAppended:
      case V4DeltaOp.rowUpserted:
        if (d.row != null) {
          _rows[d.row!.rowId] = d.row!;
          _emitRow(d.row!);
        }
      case V4DeltaOp.rowRemoved:
        if (d.fromRowId != null) _rows.remove(d.fromRowId);
      case V4DeltaOp.rowDelta:
        final row = d.deltaRowId == null ? null : _rows[d.deltaRowId];
        if (row != null && (d.append ?? '').isNotEmpty) {
          final merged = _appendDelta(row, d.path ?? '', d.append!);
          _rows[row.rowId] = merged;
          _emitDeltaText(row.rowId, d.path ?? '', d.append!);
        }
      case V4DeltaOp.stateUpdated:
        final patch = d.patch;
        if (patch != null) {
          if (patch['revision'] is num) revision = (patch['revision'] as num).toInt();
          if (patch['config'] is Map<String, dynamic>) {
            config = patch['config'] as Map<String, dynamic>;
            _emitUsage();
          }
          if (patch['control'] is Map<String, dynamic>) {
            control = patch['control'] as Map<String, dynamic>;
            _emit(SessionStateEvent(sessionId,
                status: _statusOfPhase(control?['phase']?.toString()),
                lastActiveAt: DateTime.now()));
          }
          if (patch['usage'] is Map<String, dynamic>) _emitUsage();
          if (patch['queue'] is Map<String, dynamic>) {
            queue = patch['queue'] as Map<String, dynamic>;
          }
          if (patch['backgroundWorks'] is List) {
            backgroundWorks = patch['backgroundWorks']
                .whereType<Map<String, dynamic>>()
                .toList();
          }
          if (patch['subagents'] is Map<String, dynamic>) {
            subagents = patch['subagents'] as Map<String, dynamic>;
          }
          if (patch['pendingInteractions'] is List) {
            pendingInteractions = [
              for (final i
                  in patch['pendingInteractions'] as List)
                if (i is Map<String, dynamic>) V4Interaction(i),
            ];
            _emitInteractions();
          }
        }
      default:
        _log('v4 delta ${d.op.name}（pluginUi/workflowRun 未投影）');
    }
  }

  /// row.delta 合并（path ∈ KH 枚举）。
  V4Row _appendDelta(V4Row row, String path, String append) {
    final merged = Map<String, dynamic>.from(row.raw);
    switch (path) {
      case 'text':
        merged['text'] = (row.text) + append;
      case 'inputText':
        merged['inputText'] = (row.inputText ?? '') + append;
      case 'output.text':
        final o = Map<String, dynamic>.from(
            row.raw['output'] as Map<String, dynamic>? ?? {});
        o['text'] = (row.outputText ?? '') + append;
        merged['output'] = o;
      case 'summaryText':
        merged['summaryText'] = (row.summaryText ?? '') + append;
      default:
        _log('row.delta 未知 path=$path（KH 枚举外，记录）');
    }
    return V4Row(merged);
  }

  // ---- 统一事件投影 ----

  void _emitRow(V4Row r, {bool snapshotReplay = false}) {
    switch (r.kind) {
      case V4RowKind.userInput:
        _emit(SessionStateEvent(sessionId,
            status: SessionStatus.running, lastActiveAt: DateTime.now()));
      case V4RowKind.assistantText:
        if (r.text.isNotEmpty) {
          _emit(TextDelta(sessionId, r.text));
        }
        if (r.state == 'complete' || r.state == 'interrupted') {
          _emit(SessionStateEvent(sessionId,
              status: r.state == 'complete'
                  ? SessionStatus.completed
                  : SessionStatus.cancelled,
              lastActiveAt: DateTime.now()));
        }
      case V4RowKind.reasoning:
        if (r.text.isNotEmpty) _emit(ThinkingDelta(sessionId, r.text));
      case V4RowKind.toolCall:
        final phase = switch (r.state) {
          'inputStreaming' || 'pendingApproval' => ToolPhase.started,
          'running' => ToolPhase.delta,
          'success' => ToolPhase.done,
          'error' || 'cancelled' => ToolPhase.error,
          _ => ToolPhase.delta,
        };
        _emit(ToolCallEvent(sessionId,
            callId: r.toolCallId ?? 'row-${r.rowId}',
            toolName: r.toolName ?? '?',
            phase: phase,
            summary: r.inputText,
            rawOutput: r.outputText));
        // 审批锚定的工具卡 → 子智能体入口
        if (r.childSessionId != null) {
          _emit(ToolCallEvent(sessionId,
              callId: 'sub-${r.toolCallId ?? r.rowId}',
              toolName: r.toolName ?? 'subagent',
              phase: ToolPhase.started,
              summary: r.summaryText,
              childSessionId: r.childSessionId));
        }
      case V4RowKind.subagent:
        if (r.childSessionId != null) {
          _emit(ToolCallEvent(sessionId,
              callId: 'subagent-${r.rowId}',
              toolName: 'subagent:${r.summaryText ?? r.toolName ?? ''}',
              phase: ToolPhase.started,
              summary: r.summaryText,
              childSessionId: r.childSessionId));
        }
      case V4RowKind.turnHeader:
        _emit(SessionStateEvent(sessionId,
            status: switch (r.state) {
              'running' => SessionStatus.running,
              'completedSuccess' => SessionStatus.completed,
              'completedInterrupted' => SessionStatus.cancelled,
              'failed' => SessionStatus.error,
              _ => SessionStatus.unknown,
            },
            lastActiveAt: DateTime.now()));
      case V4RowKind.artifact:
      case V4RowKind.hookInvocation:
      case V4RowKind.timelineMarker:
      case V4RowKind.unreadable:
        _log('row kind=${r.sourceKind}（未投影）');
    }
  }

  void _emitDeltaText(int rowId, String path, String append) {
    switch (path) {
      case 'text':
        _emit(TextDelta(sessionId, append));
      case 'summaryText':
      case 'inputText':
      case 'output.text':
        // 工具输出增量 → 执行卡片 rawOutput 语义（callId 用 rowId 稳定键）
        _emit(ToolCallEvent(sessionId,
            callId: 'row-$rowId',
            toolName: '?',
            phase: ToolPhase.delta,
            rawOutput: append));
    }
  }

  void _emitInteractions() {
    for (final i in pendingInteractions) {
      switch (i.kind) {
        case V4InteractionKind.permission:
          final opts = i.options.isNotEmpty
              ? [
                  for (final o in i.options)
                    ApprovalOption(
                        optionId: o.optionId,
                        label: o.label,
                        kind: ApprovalKind.allowOnce),
                ]
              : const [
                  ApprovalOption(
                      optionId: 'accept',
                      label: '允许',
                      kind: ApprovalKind.allowOnce),
                  ApprovalOption(
                      optionId: 'decline',
                      label: '拒绝',
                      kind: ApprovalKind.deny),
                ];
          _emit(ApprovalRequestEvent(sessionId,
              requestId: i.interactionId,
              title: '调用 ${i.toolName ?? '工具'}',
              body: i.summary ?? '',
              risk: _riskOf(i.toolName),
              options: opts));
        case V4InteractionKind.userInput:
          final prompt = i.prompt ?? '';
          if (i.freeText) {
            _emit(QuestionRequestEvent(sessionId,
                requestId: i.interactionId, prompt: prompt));
          } else if (i.options.isNotEmpty) {
            _emit(ApprovalRequestEvent(sessionId,
                requestId: i.interactionId,
                title: prompt,
                body: '请选择',
                risk: ApprovalRisk.low,
                options: [
                  for (final o in i.options)
                    ApprovalOption(
                        optionId: o.optionId,
                        label: o.label,
                        kind: ApprovalKind.custom),
                ]));
          }
        case V4InteractionKind.workspaceHookReview:
        case V4InteractionKind.pluginInstall:
          _log('interaction kind=${i.kind.name}（工作台处理，记录）');
        case V4InteractionKind.unknown:
          _log('interaction unknown kind');
      }
    }
  }

  void _emitUsage() {
    final u = config?['usage'];
    if (u is Map<String, dynamic>) {
      final cw = u['contextWindow'];
      if (cw is Map<String, dynamic>) {
        _emit(UsageEvent(sessionId,
            contextUsed: _int(cw['usedTokens']),
            contextMax: _int(cw['maxTokens'])));
      }
    }
  }

  SessionStatus _statusOfPhase(String? phase) => switch (phase) {
        'running' || 'prewarming' => SessionStatus.running,
        'completedSuccess' => SessionStatus.completed,
        'completedInterrupted' => SessionStatus.cancelled,
        'error' => SessionStatus.error,
        _ => SessionStatus.unknown,
      };

  ApprovalRisk _riskOf(String? toolName) {
    final n = (toolName ?? '').toLowerCase();
    if (n.contains('terminal') || n.contains('bash') || n.contains('exec')) {
      return ApprovalRisk.high;
    }
    if (n.contains('file') || n.contains('edit') || n.contains('write')) {
      return ApprovalRisk.medium;
    }
    return ApprovalRisk.low;
  }

  int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
}
