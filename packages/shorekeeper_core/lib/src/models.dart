/// 统一域模型 —— 平台协议对象到 UI 的投影。
library;

import 'dart:typed_data';

import 'events.dart' show SessionStatus;

/// 会话来源平台。vcp = VCPChat 黑海岸桥的会话（无独立适配器——桥数据面
/// 直连，AppController 在统一列表里并入其 topics；复测 #17 项 5）。
enum AgentPlatform { dsh, zcode, antigravity, vcp }

extension AgentPlatformX on AgentPlatform {
  String get label => switch (this) {
        AgentPlatform.dsh => 'DSH',
        AgentPlatform.zcode => 'ZCode',
        AgentPlatform.antigravity => 'Antigravity',
        AgentPlatform.vcp => 'VCP',
      };
}

/// 统一会话摘要（会话列表卡片数据源）。
class AgentSessionSummary {
  const AgentSessionSummary({
    required this.platform,
    required this.sessionId,
    required this.title,
    required this.status,
    required this.lastActiveAt,
    this.subtitle,
    this.running = false,
    this.waitingApproval = false,
    this.archived = false,
  });

  final AgentPlatform platform;
  final String sessionId;
  final String title;
  final String? subtitle;
  final SessionStatus status;
  final DateTime lastActiveAt;
  final bool running;
  final bool waitingApproval;

  /// 已归档（复测 #15 项 1a：ZCode「会话全同步」要求归档会话也能从侧边栏
  /// 找回；列表 UI 默认隐藏、开关打开后显示。DSH 等平台沿用引擎侧行为）。
  final bool archived;
}

/// 单条对话消息（回放/历史页渲染单元）。
class AgentTurn {
  const AgentTurn({
    required this.role,
    required this.text,
    this.toolCalls = const [],
    this.at,
  });

  /// user | assistant | tool
  final String role;
  final String text;
  final List<AgentToolCall> toolCalls;
  final DateTime? at;

  /// 便捷投影：用户侧文本（非 user 消息为空）。
  String get prompt => role == 'user' ? text : '';

  /// 便捷投影：助手侧文本（user 消息为空）。
  String get response => role == 'user' ? '' : text;
}

class AgentToolCall {
  const AgentToolCall({
    required this.callId,
    required this.toolName,
    this.summary,
    this.rawOutput,
  });
  final String callId;
  final String toolName;
  final String? summary;
  final String? rawOutput;
}

/// 已配对设备（ZCode 多设备；DSH 单实例也复用此结构）。
class PairedDevice {
  const PairedDevice({
    required this.id,
    required this.platform,
    required this.label,
    required this.addedAt,
    this.lastUsedAt,
    this.lastConnectedAt,
    this.credentialInvalid = false,
  });

  /// 本地 uuid（命名空间键），与平台侧 sid 无关。
  final String id;
  final AgentPlatform platform;

  /// 用户可读别名（如「书桌台机」「客厅工作站」）。
  final String label;
  final DateTime addedAt;
  final DateTime? lastUsedAt;
  final DateTime? lastConnectedAt;

  /// 凭据失效标记：true 时 UI 提示重新生成二维码，但保留条目。
  final bool credentialInvalid;

  PairedDevice copyWith({
    String? label,
    DateTime? lastUsedAt,
    DateTime? lastConnectedAt,
    bool? credentialInvalid,
  }) =>
      PairedDevice(
        id: id,
        platform: platform,
        label: label ?? this.label,
        addedAt: addedAt,
        lastUsedAt: lastUsedAt ?? this.lastUsedAt,
        lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
        credentialInvalid: credentialInvalid ?? this.credentialInvalid,
      );
}

/// 发送前挂起的附件。
class PendingAttachment {
  const PendingAttachment({
    required this.path,
    this.name,
    this.mime,
    this.bytes,
  });
  final String path;
  final String? name;
  final String? mime;

  /// 原始字节（可选）。DSH 走路径上传（引擎 binary 路由按 path 读）；
  /// ZCode 的 v4/attachment 三段式只收字节——UI 侧把文件读进内存后传入。
  final Uint8List? bytes;
}
