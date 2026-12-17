/// `$events` 流的帧解析 —— ready / emit / waterfall / cancel。
library;

/// 服务端 ready 帧（$events 流首帧）。
class DshEventReady {
  DshEventReady(Map<String, dynamic> json)
      : clientId = json['clientId'] as String? ?? '',
        home = ((json['host'] as Map<String, dynamic>?)?['home']) as String? ?? '';
  final String clientId;
  final String home;
}

/// 一条转发事件。
class DshEventFrame {
  DshEventFrame(Map<String, dynamic> json)
      : type = json['type'] as String? ?? '',
        event = json['event'] as String?,
        eventId = json['eventId'] as String?,
        agentId = json['agentId'] as String?,
        args = json['args'] is List ? (json['args'] as List) : null,
        request = json['request'] is Map<String, dynamic>
            ? json['request'] as Map<String, dynamic>
            : null;

  /// emit | waterfall | cancel
  final String type;
  final String? event;
  final String? eventId;
  final String? agentId;
  final List<Object?>? args;
  final Map<String, dynamic>? request;
}

/// 事件应答 outcome（POST /api/$events/result）。
enum DshEventOutcome { result, next, rejected }
