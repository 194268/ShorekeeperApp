import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../ag/agy_connector_client.dart';

/// Antigravity 适配器（复测 #17 项 4 重构）——**唯一路径 = `agy acp` CLI 连接器**。
///
/// 历史背景：docs/phase0/05 时代的 Custom Tabs（antigravity.google.com/r/`<id>`
/// 远控页面 + Google OAuth）路线在 #17 按用户决定**整体移除**——Web 页面路线
/// 有三层协议级死结（Google 禁嵌入式 OAuth、登录态在 Chrome cookie 不可导出、
/// 信令 WebRTC 在用户网络不可达），而连接器（PC 侧 spawn `agy acp`，App 经
/// WebSocket+token 驱动）已提供完整会话面。App 内不再保留任何 WebView/
/// Custom Tabs 并行入口。
///
/// 结构（#17 项 4「统一 AG Shell」）：
/// - 连接器客户端实例由适配器**唯一持有**（此前 Shell 每次进入都新建并重连，
///   连接随页面销毁而断；现在连接跨页面持续、restoreOnBoot 即自动重连）；
/// - 状态镜像：连接器状态 → [AdapterStatus]（auth/link 一一映射）；
/// - 统一事件流：连接器转录/审批 → SessionStateEvent / ApprovalRequestEvent
///   ——跨平台搜索（项 5）、回复完成提醒、审批提示因此全部覆盖 AG。
class AntigravityAdapter extends ChangeNotifier implements AgentAdapter {
  AntigravityAdapter();

  final AgyConnectorClient connector = AgyConnectorClient();

  final _statusN = ValueNotifier<AdapterStatus>(const AdapterStatus());
  final _eventsController = StreamController<AgentEvent>.broadcast();

  CredentialVault? _vault;
  AdapterLog? _log;
  VoidCallback? _connectorListener;
  bool _disposed = false;

  static const _vaultNs = 'agy.connector';

  @override
  AgentPlatform get platform => AgentPlatform.antigravity;

  @override
  ValueListenable<AdapterStatus> get status => _statusN;

  @override
  Stream<AgentEvent> get events => _eventsController.stream;

  void _logLine(String m) => _log?.line('ag', m);

  void _setStatus(AdapterStatus s) {
    _statusN.value = s;
    notifyListeners();
  }

  @override
  Future<void> init(CredentialVault vault, AdapterLog log) async {
    _vault = vault;
    _log = log;
    // 加密持久化（命名空间 agy.connector：token / secret；URL 在 prefs）。
    connector.secretReader = (k) => vault.readSecret(_vaultNs, k);
    connector.secretWriter = (k, v) => vault.writeSecret(_vaultNs, k, v);
    connector.secretDeleter = (k) => vault.deleteSecret(_vaultNs, k);
    // 连接器 → 适配器：状态镜像 + 统一事件（搜索/提醒/审批提示的数据源）。
    _connectorListener = _mirrorConnector;
    connector.addListener(_mirrorConnector);
    _logLine('adapter init (connector-backed)');
  }

  /// 连接器状态 → 统一 AdapterStatus + AgentEvent 流。
  void _mirrorConnector() {
    if (_disposed) return;
    switch (connector.state) {
      case ConnectorState.ready:
        _setStatus(AdapterStatus(
          auth: AuthState.authenticated,
          link: LinkState.connected,
          lastConnectedAt: DateTime.now(),
        ));
        // 活跃会话的流式进度 → 驱动首页会话列表刷新与回复完成提醒。
        final sid = connector.activeSessionId;
        if (sid != null) {
          final turns = connector.transcriptOf(sid);
          final streaming = turns.any((t) => t.streaming);
          _eventsController.add(SessionStateEvent(
            sid,
            status: streaming ? SessionStatus.running : SessionStatus.unknown,
            title: _sessionTitle(sid),
            lastActiveAt: DateTime.now(),
          ));
        }
      case ConnectorState.connecting:
        _setStatus(AdapterStatus(
          auth: AuthState.authenticating,
          link: LinkState.connecting,
          detail: '连接器连接中…',
        ));
      case ConnectorState.needsAuth:
        _setStatus(AdapterStatus(
          auth: AuthState.expired,
          link: LinkState.disconnected,
          detail: connector.error ?? 'token 被拒——请重新输入',
        ));
      case ConnectorState.idle:
        final err = connector.error;
        _setStatus(AdapterStatus(
          auth: _statusN.value.auth == AuthState.unauthenticated
              ? AuthState.unauthenticated
              : _statusN.value.auth,
          link: LinkState.disconnected,
          detail: err,
        ));
    }
  }

  String _sessionTitle(String sid) {
    for (final s in connector.sessions) {
      if (s.id == sid) return s.title;
    }
    return 'Antigravity 会话';
  }

  @override
  Future<void> restoreOnBoot() async {
    await connector.loadSaved();
    if (connector.savedUrl.isEmpty) {
      _logLine('restore: 无连接器存档（未连接过）');
      return;
    }
    _logLine('restore: 自动重连连接器 ${connector.savedUrl}');
    await connector.reconnectIfSaved();
  }

  // ---- 认证（连接器即认证；旧 Custom Tabs 路线已整体移除） ----

  @override
  Future<AuthResult> loginFromUrl(Uri url, {String? label}) async =>
      const AuthResult(false,
          error: 'AG 唯一路径 = agy acp CLI 连接器（AG Shell → 连接器卡）。'
              'Custom Tabs 远控页面路线已移除（协议三层死结，docs/phase0/16 §7）');

  @override
  Future<AuthResult> completeExternalLogin(Map<String, String> callbackParams) async =>
      const AuthResult(false, error: 'AG 走连接器，无外部登录回调');

  // ---- 会话（连接器委托：统一搜索/深链由此覆盖 AG） ----

  @override
  Future<List<AgentSessionSummary>> listSessions() async {
    // 未连接时返回空（不编造）；连接中/已连接都投影当前列表。
    return [
      for (final s in connector.sessions)
        AgentSessionSummary(
          platform: platform,
          sessionId: s.id,
          title: s.title,
          subtitle: s.cwd.isNotEmpty ? s.cwd : null,
          status: connector.isStreaming(s.id)
              ? SessionStatus.running
              : SessionStatus.unknown,
          lastActiveAt: s.updatedAt ?? DateTime.now(),
          running: connector.isStreaming(s.id),
        ),
    ];
  }

  @override
  Future<void> openSession(String sessionId) async {
    connector.openSession(sessionId);
  }

  @override
  Future<void> closeSession(String sessionId) async {}

  @override
  Future<List<AgentTurn>> history(String sessionId, {int limit = 100}) => Future.value([
        for (final t in connector.transcriptOf(sessionId).take(limit))
          AgentTurn(
            role: t.kind == 'user' ? 'user' : 'assistant',
            text: t.text,
          ),
      ]);

  @override
  Future<void> sendMessage(String sessionId, String text,
      {List<PendingAttachment>? attachments}) async {
    if (!connector.connected) {
      throw StateError('AG 连接器未连接');
    }
    connector.sendPrompt(sessionId, text);
  }

  @override
  Future<void> queueMessage(String sessionId, String text) =>
      sendMessage(sessionId, text);

  @override
  Future<void> interrupt(String sessionId) async {
    connector.interrupt(sessionId);
  }

  @override
  Future<void> respondApproval(String requestId, ApprovalOption decision) async {
    // 连接器审批选项 id 即 ACP optionId；拒绝选项按 id 语义由连接器映射词表。
    connector.answerApproval(requestId, decision.optionId);
  }

  @override
  Future<void> answerQuestion(String requestId, String text) async {}

  @override
  Future<void> switchModel(String sessionId,
      {String? provider, String? model, String? thought}) async {
    // ACP config options：模型/思考都是标准选项——按 category 匹配下发。
    final opts = connector.configOf(sessionId);
    if (model != null) {
      for (final o in opts.where((o) => o.category == 'model' && o.isSelect)) {
        for (final c in o.options) {
          if (c.value == model || c.name == model) {
            connector.setConfig(sessionId, o.id, c.value);
            return;
          }
        }
      }
    }
    if (thought != null) {
      for (final o
          in opts.where((o) => o.category == 'thought_level' && o.isSelect)) {
        for (final c in o.options) {
          if (c.value == thought || c.name == thought) {
            connector.setConfig(sessionId, o.id, c.value);
            return;
          }
        }
      }
    }
    _logLine('switchModel：ACP 未声明对应 config option（model=$model thought=$thought）');
  }

  // ---- 设备（连接器即设备；设备册保留旧 AG 命名空间清理能力） ----

  @override
  Future<List<PairedDevice>> listDevices() async => [
        PairedDevice(
          id: 'agy-connector',
          platform: platform,
          label: connector.savedUrl.isEmpty
              ? 'Antigravity 连接器（未配置）'
              : 'Antigravity 连接器',
          addedAt: DateTime.now(),
          lastConnectedAt: _statusN.value.lastConnectedAt,
          credentialInvalid: connector.state == ConnectorState.needsAuth,
        ),
      ];

  @override
  Future<void> renameDevice(String deviceId, String label) async {}

  @override
  Future<void> switchDevice(String deviceId) async {}

  @override
  Future<void> forgetDevice(String deviceId) async {
    // 清空连接器存档（加密 token/secret + URL）。
    await connector.disconnect();
    final vault = _vault;
    if (vault != null) {
      await vault.deleteNamespace(_vaultNs);
    }
    connector
      ..savedToken = ''
      ..savedSecret = '';
    _logLine('forgetDevice：连接器存档已清除');
  }

  @override
  Future<void> disconnect() async {
    await connector.disconnect();
  }

  @override
  Future<void> logout({bool wipeCredentials = true}) async {
    if (wipeCredentials) {
      await forgetDevice('agy-connector');
    } else {
      await connector.disconnect();
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final l = _connectorListener;
    if (l != null) connector.removeListener(l);
    connector.dispose();
    _statusN.dispose();
    await _eventsController.close();
    super.dispose();
  }
}
