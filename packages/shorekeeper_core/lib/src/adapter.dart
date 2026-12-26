/// AgentAdapter —— 三平台适配器的统一合同。
///
/// 实现者：DshAdapter / ZcodeAdapter / AntigravityAdapter（各自在 app 层装配，
/// 协议细节封在 packages/dsh_client、packages/zcode_client 等包内）。
library;

import 'package:flutter/foundation.dart';

import 'events.dart';
import 'models.dart';
import 'vault.dart';

enum AuthState { unauthenticated, authenticating, authenticated, expired, failed }

enum LinkState { disconnected, connecting, connected, reconnecting }

class AdapterStatus {
  const AdapterStatus({
    this.auth = AuthState.unauthenticated,
    this.link = LinkState.disconnected,
    this.detail,
    this.lastConnectedAt,
  });

  final AuthState auth;
  final LinkState link;

  /// 人类可读的当前细节（探测中/凭据失效/重连第 n 次等）。
  final String? detail;
  final DateTime? lastConnectedAt;

  AdapterStatus copyWith({
    AuthState? auth,
    LinkState? link,
    String? detail,
    DateTime? lastConnectedAt,
    bool clearDetail = false,
  }) =>
      AdapterStatus(
        auth: auth ?? this.auth,
        link: link ?? this.link,
        // 复测 #12 修复：clearDetail+detail 同传时 detail 必须胜出 ——
        // 旧实现把「配对被占用 / 桌面未响应引导」等精确文案全部清成 null，
        // 用户在真机上永远看不到失败原因。
        detail: detail != null ? detail : (clearDetail ? null : this.detail),
        lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
      );
}

class AuthResult {
  const AuthResult(this.ok, {this.error, this.device});
  final bool ok;
  final String? error;
  final PairedDevice? device;
}

/// 适配器诊断日志接收器（调试页展示，协议纪律：未知事件只记录不崩溃）。
abstract class AdapterLog {
  void line(String scope, String message);
}

class ConsoleAdapterLog implements AdapterLog {
  @override
  void line(String scope, String message) {
    debugPrint('[$scope] $message');
  }
}

abstract class AgentAdapter {
  AgentPlatform get platform;

  /// 连接状态面板直接消费。
  ValueListenable<AdapterStatus> get status;

  /// 统一事件流（多会话合并，事件自带 sessionId）。广播流：多监听安全。
  Stream<AgentEvent> get events;

  // ---- 生命周期 ----
  Future<void> init(CredentialVault vault, AdapterLog log);

  /// 启动时静默恢复：读加密凭据 → 重连。
  /// 成功 = authenticated；失败 = failed/expired，但保留设备元数据。
  Future<void> restoreOnBoot();

  Future<void> disconnect();

  // ---- 认证（URL 认证路径，不要求用户配置 API Key/SSH） ----
  /// DSH：接入地址（如 `http://host:3081`，网关自动鉴权）；ZCode：配对 URL（V1/V2 双兼容）；
  /// Antigravity：`https://antigravity.google.com/r/<id>`。
  Future<AuthResult> loginFromUrl(Uri url, {String? label});

  /// Antigravity 专用：Custom Tabs 登录完成后注入回调参数。
  Future<AuthResult> completeExternalLogin(Map<String, String> callbackParams);

  /// [wipeCredentials] = true 时删除保险库内本平台全部密文。
  Future<void> logout({bool wipeCredentials = true});

  // ---- 会话 ----
  Future<List<AgentSessionSummary>> listSessions();

  /// 打开会话 = 触发订阅，事件流入 [events]。
  Future<void> openSession(String sessionId);

  /// 显式关闭订阅（离开会话页时调用，省流量）。
  Future<void> closeSession(String sessionId);

  Future<List<AgentTurn>> history(String sessionId, {int limit = 100});

  Future<void> sendMessage(String sessionId, String text,
      {List<PendingAttachment>? attachments});

  /// ZCode 消息排队；DSH 用 mode=queue 也归到这里。
  Future<void> queueMessage(String sessionId, String text);

  Future<void> interrupt(String sessionId);

  Future<void> respondApproval(String requestId, ApprovalOption decision);

  Future<void> answerQuestion(String requestId, String text);

  Future<void> switchModel(String sessionId,
      {String? provider, String? model, String? thought});

  // ---- 设备（ZCode 多设备；其他平台单设备实现返回单元素列表） ----
  Future<List<PairedDevice>> listDevices();
  Future<void> renameDevice(String deviceId, String label);
  Future<void> switchDevice(String deviceId);
  Future<void> forgetDevice(String deviceId);

  Future<void> dispose();
}
