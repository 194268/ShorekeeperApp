/// 三平台统一事件流。
///
/// 设计合同（docs/phase0/04-adapter-design.md）：
/// - 事件自带 [sessionId]，多会话合并进一条广播流；
/// - 未知/未建模的平台事件不允许抛异常穿透，进适配器 debug 日志；
/// - 低粒度平台（Antigravity）允许整段下发 TextDelta，UI 不得假设增量最小化。

sealed class AgentEvent {
  AgentEvent(this.sessionId);
  final String sessionId;
}

/// assistant 正文增量。
class TextDelta extends AgentEvent {
  TextDelta(super.sessionId, this.delta);
  final String delta;
}

/// 思考/推理增量（reasoning 流）。
class ThinkingDelta extends AgentEvent {
  ThinkingDelta(super.sessionId, this.delta);
  final String delta;
}

enum ToolPhase { started, delta, done, error }

/// 工具调用生命周期事件（执行活动卡片）。
class ToolCallEvent extends AgentEvent {
  ToolCallEvent(
    super.sessionId, {
    required this.callId,
    required this.toolName,
    required this.phase,
    this.summary,
    this.rawOutput,
    this.childSessionId,
  });

  final String callId;
  final String toolName;
  final ToolPhase phase;

  /// 折叠态聚合摘要。
  final String? summary;

  /// 可展开的原始输出。
  final String? rawOutput;

  /// 子智能体子会话入口（只读查看）。
  final String? childSessionId;
}

enum ApprovalRisk { low, medium, high }

enum ApprovalKind { allowOnce, allowAlways, deny, custom, freeText }

class ApprovalOption {
  const ApprovalOption({
    required this.optionId,
    required this.label,
    required this.kind,
  });
  final String optionId;
  final String label;
  final ApprovalKind kind;
}

/// 统一审批请求 —— 来源可以是 DSH waterfall、ZCode resolveInteraction、AG 网页审批。
class ApprovalRequestEvent extends AgentEvent {
  ApprovalRequestEvent(
    super.sessionId, {
    required this.requestId,
    required this.title,
    required this.body,
    required this.risk,
    required this.options,
  });

  final String requestId;
  final String title;
  final String body;
  final ApprovalRisk risk;
  final List<ApprovalOption> options;
}

enum SessionStatus {
  running,
  waitingApproval,
  completed,
  error,
  cancelled,
  unknown,
}

/// 会话状态/元数据变更（会话列表增量）。
class SessionStateEvent extends AgentEvent {
  SessionStateEvent(
    super.sessionId, {
    required this.status,
    this.title,
    this.lastActiveAt,
  });

  final SessionStatus status;
  final String? title;
  final DateTime? lastActiveAt;
}

/// 上下文用量（油表）。
class UsageEvent extends AgentEvent {
  UsageEvent(super.sessionId, {this.contextUsed, this.contextMax});
  final int? contextUsed;
  final int? contextMax;
}

/// 用户提问（需要自然语言回答，区别于结构化审批）。
class QuestionRequestEvent extends AgentEvent {
  QuestionRequestEvent(
    super.sessionId, {
    required this.requestId,
    required this.prompt,
  });
  final String requestId;
  final String prompt;
}

class AgentErrorEvent extends AgentEvent {
  AgentErrorEvent(super.sessionId, this.message, {this.fatal = false});
  final String message;
  final bool fatal;
}
