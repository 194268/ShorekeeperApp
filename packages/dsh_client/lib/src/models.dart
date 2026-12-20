/// DSH 域模型 —— /api 响应到强类型的投影。
library;

/// session/list 单项（活体验证的 14 顶层字段）。
class DshSessionRow {
  DshSessionRow(Map<String, dynamic> json)
      : sessionId = json['sessionId'] as String? ?? '',
        updatedAtMs = _intOf(json['updatedAt']),
        running = json['running'] == true,
        blank = json['blank'] == true,
        agentAvailable = json['agentAvailable'] != false,
        cwd = json['cwd'] as String?,
        parentSessionId = json['parentSessionId']?.toString(),
        asOfSeq = _asOfSeqOf(json),
        title = _titleOf(json),
        projectionValues = _valuesOf(json);

  static int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);

  /// projections.asOfSeq —— 会话日志游标，session/page 的 throughSeq 依据。
  static int? _asOfSeqOf(Map<String, dynamic> json) {
    final proj = json['projections'];
    if (proj is Map<String, dynamic>) {
      final v = proj['asOfSeq'];
      if (v is int) return v;
      if (v is num) return v.toInt();
    }
    return null;
  }

  static String? _titleOf(Map<String, dynamic> json) {
    final proj = json['projections'];
    if (proj is Map<String, dynamic>) {
      final values = proj['values'];
      if (values is Map<String, dynamic>) {
        final t = values['title'];
        if (t is String && t.isNotEmpty) return t;
        final goal = values['goal'];
        if (goal is Map<String, dynamic>) {
          final g = goal['goal'];
          if (g is Map<String, dynamic>) {
            final o = g['objective'];
            if (o is String && o.isNotEmpty) return o;
          }
        }
      }
    }
    return null;
  }

  static Map<String, dynamic> _valuesOf(Map<String, dynamic> json) {
    final proj = json['projections'];
    final values = proj is Map<String, dynamic> ? proj['values'] : null;
    return values is Map<String, dynamic> ? Map<String, dynamic>.from(values) : const {};
  }

  final String sessionId;
  final int? updatedAtMs;
  final bool running;
  final bool blank;
  final bool agentAvailable;
  final String? cwd;

  /// 子智能体会话的父会话（null = 主会话）。
  final String? parentSessionId;

  /// 投影游标（asOfSeq）—— historyPage 的 throughSeq 依据。
  final int? asOfSeq;

  /// 投影 values 快照（title / todos / tokenUsage 等，防御式透传）。
  final Map<String, dynamic> projectionValues;

  /// 投影标题（title → goal.objective 回退）。
  final String? title;

  DateTime? get updatedAt => updatedAtMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(updatedAtMs!);

  static List<DshSessionRow> listFromValue(Object? value) {
    final items = value is Map<String, dynamic> ? value['items'] : null;
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(DshSessionRow.new)
        .toList(growable: false);
  }
}

/// 会话历史的单条轮次（session/page 投影：user/message + assistant/message 事件对）。
class DshTurn {
  const DshTurn({
    required this.prompt,
    required this.response,
    this.seq,
    this.toolNames = const [],
  });
  final String prompt;
  final String response;
  final int? seq;
  final List<String> toolNames;
}
