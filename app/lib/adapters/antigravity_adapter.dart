import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

/// Antigravity 适配器 —— docs/phase0/05 结论：纯 WebView 承载 Google OAuth 不可行
/// （disallowed_useragent），主路径 = Custom Tabs 外部登录 + 远控 URL 直开。
///
/// 模型（05 §3）：凭据本质 = Chrome Cookie + instance URL。App 侧持久化
/// instance-id/会话元数据（明文元数据册即可，无 token 类凭据可加密）。
/// 自动恢复 = 重开 Custom Tabs 时 Chrome 已登录，直接进工作台。
///
/// 事件保真度低于 DSH/ZCode（05 §4）：无原生 token 流，统一事件流里
/// TextDelta 整段下发。本阶段落地：instance URL 登录/恢复 + Custom Tabs
/// 回调接线点 + 会话占位事件；信令/页面状态机在 Phase 3 按
/// agy-go `AgyRemoteControlProcess.kt` 判据移植（外部依赖阻塞点已注明）。
class AntigravityAdapter extends ChangeNotifier implements AgentAdapter {
  AntigravityAdapter();

  final _statusN = ValueNotifier<AdapterStatus>(const AdapterStatus());
  final _eventsController = StreamController<AgentEvent>.broadcast();

  CredentialVault? _vault;
  AdapterLog? _log;

  String? _instanceId;
  String? _instanceUrl;
  static const _namespacePrefix = 'ag';

  /// 远控 URL 形态（agy-go 实证）：https://antigravity.google.com/r/<instance-id>
  static final _instanceUrlRe =
      RegExp(r'^https://antigravity\.google\.com/r/([A-Za-z0-9_-]+)/?$');

  @override
  AgentPlatform get platform => AgentPlatform.antigravity;

  @override
  ValueListenable<AdapterStatus> get status => _statusN;

  @override
  Stream<AgentEvent> get events => _eventsController.stream;

  bool get hasInstance => _instanceId != null;

  /// Custom Tabs 打开回调的接线点（UI 层注入：platform 唤起 + 结果回传）。
  @visibleForTesting
  Future<AuthResult> Function(Uri url)? customTabsLauncher;

  void _logLine(String m) => _log?.line('ag', m);

  void _setStatus(AdapterStatus s) {
    _statusN.value = s;
    notifyListeners();
  }

  @override
  Future<void> init(CredentialVault vault, AdapterLog log) async {
    _vault = vault;
    _log = log;
    final namespaces = await vault.namespaces();
    final ns = namespaces.where((n) => n.startsWith('$_namespacePrefix/')).firstOrNull;
    if (ns != null) {
      _instanceId = await vault.readSecret(ns, 'instanceId');
      _instanceUrl = await vault.readSecret(ns, 'instanceUrl');
    }
    _logLine('adapter init (instance=${_instanceId != null})');
  }

  // ---- 认证 ----

  @override
  Future<AuthResult> loginFromUrl(Uri url, {String? label}) async {
    final vault = _vault;
    if (vault == null) return const AuthResult(false, error: 'adapter not initialized');
    final m = _instanceUrlRe.firstMatch(url.toString());
    if (m == null) {
      return const AuthResult(false,
          error: '不是有效的 Antigravity 远控 URL（https://antigravity.google.com/r/<id>）');
    }
    _instanceId = m.group(1)!;
    _instanceUrl = 'https://antigravity.google.com/r/$_instanceId';
    // 05 §3：无 token 类凭据可加密；instance URL/元数据入密文册保持一致性
    await vault.writeSecret('$_namespacePrefix/$_instanceId', 'instanceId', _instanceId!);
    await vault.writeSecret('$_namespacePrefix/$_instanceId', 'instanceUrl', _instanceUrl!);

    // Google 登录在 Custom Tabs 完成（人工步骤，UI 提示）；App 侧标记为已配对，
    // 页面登录态判定交由 customTabsLauncher 回调/重开检测。
    _setStatus(AdapterStatus(
      auth: AuthState.authenticating,
      link: LinkState.connecting,
      detail: '已配对 instance，等待 Custom Tabs 完成 Google 登录…',
    ));
    final launcher = customTabsLauncher;
    if (launcher != null) {
      final r = await launcher(Uri.parse(_instanceUrl!));
      if (r.ok) {
        _setStatus(AdapterStatus(
          auth: AuthState.authenticated,
          link: LinkState.connected,
          lastConnectedAt: DateTime.now(),
          detail: '远控工作台已打开（Chrome 全局 Cookie）',
        ));
        return AuthResult(true,
            device: PairedDevice(
              id: _instanceId!,
              platform: platform,
              label: label ?? 'Antigravity $_instanceId',
              addedAt: DateTime.now(),
              lastConnectedAt: DateTime.now(),
            ));
      }
      _setStatus(AdapterStatus(
          auth: AuthState.expired,
          link: LinkState.disconnected,
          detail: r.error ?? 'Custom Tabs 未完成'));
      return r;
    }
    // 未接 launcher（纯后端配置）：记录为待人工步骤
    _setStatus(const AdapterStatus(
        auth: AuthState.authenticating,
        link: LinkState.disconnected,
        detail: '已保存 instance URL，待人工打开 Custom Tabs 登录'));
    return AuthResult(true,
        device: PairedDevice(
          id: _instanceId!,
          platform: platform,
          label: label ?? 'Antigravity $_instanceId',
          addedAt: DateTime.now(),
        ));
  }

  @override
  Future<AuthResult> completeExternalLogin(Map<String, String> callbackParams) async {
    // Custom Tabs 回调：{instanceId, state} 或 {error}
    final error = callbackParams['error'];
    if (error != null) {
      _setStatus(AdapterStatus(
          auth: AuthState.failed, link: LinkState.disconnected, detail: '登录中断：$error'));
      return AuthResult(false, error: '外部登录失败：$error');
    }
    final id = callbackParams['instanceId'] ?? _instanceId;
    if (id == null) return const AuthResult(false, error: '回调缺 instanceId');
    _setStatus(AdapterStatus(
      auth: AuthState.authenticated,
      link: LinkState.connected,
      lastConnectedAt: DateTime.now(),
      detail: 'Google 登录完成（Chrome 持久会话）',
    ));
    return AuthResult(true,
        device: PairedDevice(
          id: id,
          platform: platform,
          label: 'Antigravity $id',
          addedAt: DateTime.now(),
          lastConnectedAt: DateTime.now(),
        ));
  }

  @override
  Future<void> restoreOnBoot() async {
    if (_instanceId == null) return;
    // 05 §3：Chrome Cookie 天然持久 → 用户侧零操作恢复；
    // App 侧只重验 instance URL 存在性（不发起网络请求，失效在打开时判定）
    _setStatus(AdapterStatus(
      auth: AuthState.authenticating,
      link: LinkState.disconnected,
      detail: 'Antigravity instance 已配对，打开时验证登录态',
    ));
    _logLine('restore: instance=$_instanceId（Custom Tabs 打开时验证）');
  }

  // ---- 会话（Phase 3：页面状态机/datachannel 事件源） ----

  @override
  Future<List<AgentSessionSummary>> listSessions() async => const [];

  @override
  Future<void> openSession(String sessionId) async {
    _logLine('openSession → Phase 3（信令协议现场抓包评估，05 §2 方案 B）');
  }

  @override
  Future<void> closeSession(String sessionId) async {}

  @override
  Future<List<AgentTurn>> history(String sessionId, {int limit = 100}) async =>
      const [];

  @override
  Future<void> sendMessage(String sessionId, String text,
          {List<PendingAttachment>? attachments}) async =>
      throw UnimplementedError('AG 原生发送需 WebRTC datachannel（Phase 3 方案 B）');

  @override
  Future<void> queueMessage(String sessionId, String text) =>
      sendMessage(sessionId, text);

  @override
  Future<void> interrupt(String sessionId) async {}

  @override
  Future<void> respondApproval(String requestId, ApprovalOption decision) async {
    _logLine('respondApproval 占位（AG 审批走工作台页面，App 内快捷跳转）');
    _eventsController.add(SessionStateEvent('',
        status: SessionStatus.unknown,
        title: 'AG 审批请在打开的工作台完成'));
  }

  @override
  Future<void> answerQuestion(String requestId, String text) async {}

  @override
  Future<void> switchModel(String sessionId,
      {String? provider, String? model, String? thought}) async {}

  // ---- 设备（单 instance） ----

  @override
  Future<List<PairedDevice>> listDevices() async => [
        if (_instanceId != null)
          PairedDevice(
            id: _instanceId!,
            platform: platform,
            label: 'Antigravity $_instanceId',
            addedAt: DateTime.now(),
            lastConnectedAt: _statusN.value.lastConnectedAt,
          ),
      ];

  @override
  Future<void> renameDevice(String deviceId, String label) async {
    await _vault?.writeSecret('$_namespacePrefix/$deviceId', 'label', label);
  }

  @override
  Future<void> switchDevice(String deviceId) async {}

  @override
  Future<void> forgetDevice(String deviceId) async {
    await _vault?.deleteNamespace('$_namespacePrefix/$deviceId');
    if (_instanceId == deviceId) {
      _instanceId = null;
      _instanceUrl = null;
      _setStatus(const AdapterStatus(
          auth: AuthState.unauthenticated, link: LinkState.disconnected));
    }
  }

  @override
  Future<void> disconnect() async {
    _setStatus(_statusN.value.copyWith(
        link: LinkState.disconnected, clearDetail: true, detail: '已断开（Custom Tabs 关闭）'));
  }

  @override
  Future<void> logout({bool wipeCredentials = true}) async {
    if (wipeCredentials && _instanceId != null) {
      await forgetDevice(_instanceId!);
    }
  }

  @override
  Future<void> dispose() async {
    _statusN.dispose();
    await _eventsController.close();
    super.dispose();
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
