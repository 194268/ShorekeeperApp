import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:zcode_client/zcode_client.dart';

/// ZCode 适配器 —— zcode_client（V2 云 relay）→ 统一事件流投影。
///
/// 已实证可用：配对 URL 解析、凭据加密持久化、V2 relay 握手/心跳/重连/KICKED、
/// 会话列表订阅（sessions-index snapshot 字段已文档化）、审批/提问推送帧投影
/// （notification kind: question|approval|plan|task_completed|task_failed）。
///
/// 占位（协议细节缺 ground truth，Phase 3 现场验证后补）：
/// - Conversation V4 rpc-frame 传输（Layer 2/3 二进制编解码）→
///   [ConversationV4Transport] 接口；sendMessage/openSession 等经它下发，
///   当前实现记录 TODO 并以「不支持」结果返回，不猜协议形状。
class ZcodeAdapter extends ChangeNotifier implements AgentAdapter {
  ZcodeAdapter();

  final _statusN = ValueNotifier<AdapterStatus>(const AdapterStatus());
  final _eventsController = StreamController<AgentEvent>.broadcast();
  final _logLines = <String>[];

  CredentialVault? _vault;
  AdapterLog? _log;
  ZcodeRelayV2Client? _relay;
  StreamSubscription<RelayFrame>? _frameSub;
  StreamSubscription<RelayState>? _stateSub;
  bool _disposed = false;

  /// 多设备：deviceId → 密文 namespace `zcode/<deviceId>`。
  final Map<String, ZcodeDeviceMeta> _devices = {};
  String? _activeDeviceId;

  /// V2 会话索引缓存（sessionId → 摘要），subscribeSessionsIndexV4 snapshot+delta 维护。
  final Map<String, ZcodeSessionRow> _sessionRows = {};

  /// Conversation V4 传输占位（Phase 3 实现 rpc-frame 分片 + IPC 二进制后接通）。
  @visibleForTesting
  ConversationV4Transport? conversationTransport;

  @override
  AgentPlatform get platform => AgentPlatform.zcode;

  @override
  ValueListenable<AdapterStatus> get status => _statusN;

  @override
  Stream<AgentEvent> get events => _eventsController.stream;

  bool get hasDevice => _activeDeviceId != null;

  void _logLine(String m) {
    _logLines.add('${DateTime.now().toIso8601String()} $m');
    if (_logLines.length > 500) _logLines.removeRange(0, 100);
    _log?.line('zcode', m);
  }

  void _setStatus(AdapterStatus s) {
    _statusN.value = s;
    notifyListeners();
  }

  @override
  Future<void> init(CredentialVault vault, AdapterLog log) async {
    _vault = vault;
    _log = log;
    await _loadDeviceMeta();
    _logLine('adapter init (${_devices.length} devices)');
  }

  // ---- 设备元数据（明文册）与凭据（密文册） ----

  Future<void> _loadDeviceMeta() async {
    final vault = _vault;
    if (vault == null) return;
    final namespaces = await vault.namespaces();
    for (final ns in namespaces.where((n) => n.startsWith('zcode/'))) {
      final id = ns.split('/').last;
      final label = await vault.readSecret(ns, 'label');
      final host = await vault.readSecret(ns, 'host');
      final url = await vault.readSecret(ns, 'url');
      if (url == null) continue;
      _devices[id] = ZcodeDeviceMeta(
        deviceId: id,
        label: label ?? host ?? 'ZCode',
        host: host,
      );
    }
  }

  Future<void> _persistDevice(PairUrl pair, {required bool setActive}) async {
    final vault = _vault;
    if (vault == null) return;
    final id = _deviceIdOf(pair);
    final ns = 'zcode/$id';
    await vault.writeSecret(ns, 'url', _canonicalSecret(pair));
    await vault.writeSecret(ns, 'sid', pair.sid);
    if (pair.hash != null) await vault.writeSecret(ns, 'hash', pair.hash!);
    if (pair.mid != null) await vault.writeSecret(ns, 'mid', pair.mid!);
    if (pair.host != null) await vault.writeSecret(ns, 'host', pair.host!);
    await vault.writeSecret(ns, 'label', pair.name ?? pair.host ?? 'ZCode');
    _devices[id] = ZcodeDeviceMeta(
      deviceId: id,
      label: pair.name ?? pair.host ?? 'ZCode',
      host: pair.host,
    );
    if (setActive) _activeDeviceId = id;
  }

  /// 保险库存整串 URL 密文（V1 含 hash —— sid+hash 泄露=完全授权）。
  String _canonicalSecret(PairUrl pair) => pair.isV2
      ? 'v2|${pair.sid}|${pair.mid ?? ''}'
      : 'v1|${pair.host}:${pair.port}|${pair.sid}|${pair.hash}';

  String _deviceIdOf(PairUrl pair) {
    // 同一目标（V2 按 sid；V1 按 host:port+sid）稳定映射一个设备条目
    final basis = pair.isV2 ? 'v2-${pair.sid}' : 'v1-${pair.host}:${pair.port}-${pair.sid}';
    return basis.hashCode.toUnsigned(32).toRadixString(36).padLeft(7, '0');
  }

  // ---- 认证 ----

  @override
  Future<AuthResult> loginFromUrl(Uri url, {String? label}) async {
    final vault = _vault;
    if (vault == null) return const AuthResult(false, error: 'adapter not initialized');
    final pair = tryParsePairUrl(url.toString());
    if (pair == null) {
      return const AuthResult(false,
          error: '不是有效的 ZCode 配对 URL（V1 需 sid+hash+t；V2 需 remote/v4 + sid+mid）');
    }
    _setStatus(AdapterStatus(
        auth: AuthState.authenticating,
        link: LinkState.connecting,
        detail: '配对 URL 已解析（V${pair.version}），正在连接 relay…'));
    try {
      await _persistDevice(pair, setActive: true);
      final relay = _relayOf(pair);
      _wireRelay(relay);
      final ack = await relay.connect(pair.sid, deviceName: pair.name ?? 'shorekeeper');
      if (ack != null && ack.type == 'error') {
        final code = ack.errorCode ?? 'UNKNOWN';
        _setStatus(AdapterStatus(
          auth: code == 'AUTH_FAILED' ? AuthState.failed : AuthState.authenticating,
          link: LinkState.disconnected,
          detail: 'relay 拒绝：$code',
        ));
        return AuthResult(false, error: 'relay 错误 $code（${ack.raw['message'] ?? ''}）');
      }
      if (relay.state == RelayState.paired || relay.state == RelayState.waitingPair) {
        _setStatus(AdapterStatus(
          auth: AuthState.authenticated,
          link: relay.state == RelayState.paired
              ? LinkState.connected
              : LinkState.connecting,
          lastConnectedAt: DateTime.now(),
          detail: '已配对（V${pair.version}）${pair.name != null ? ' · ${pair.name}' : ''}',
        ));
        return AuthResult(true,
            device: PairedDevice(
              id: _deviceIdOf(pair),
              platform: platform,
              label: pair.name ?? pair.host ?? 'ZCode',
              addedAt: DateTime.now(),
              lastConnectedAt: DateTime.now(),
            ));
      }
      // V2 需要 z.ai JWT（实测 401）—— OAuth 人工步骤
      _setStatus(const AdapterStatus(
          auth: AuthState.expired,
          link: LinkState.disconnected,
          detail: '需要 z.ai 登录（terminal token 401，实测确认）'));
      return const AuthResult(false,
          error: 'V2 云 relay 需要 z.ai JWT：请在桌面端已登录的账号体系完成 OAuth 后注入');
    } on RelayAuthRequired catch (e) {
      _setStatus(AdapterStatus(
          auth: AuthState.expired,
          link: LinkState.disconnected,
          detail: '$e'));
      return AuthResult(false, error: '$e');
    } catch (e) {
      _logLine('login failed: $e');
      _setStatus(AdapterStatus(
          auth: AuthState.failed, link: LinkState.disconnected, detail: '$e'));
      return AuthResult(false, error: e.toString());
    }
  }

  ZcodeRelayV2Client _relayOf(PairUrl pair) {
    final relay = _relay;
    if (relay != null) return relay;
    return _relay = ZcodeRelayV2Client(
      apiOrigin: ZcodeRelayV2.defaultApiOrigin,
      tokenProvider: _JwtInjectionProvider(this),
    );
  }

  /// terminal token 的 JWT 注入点：OAuth 完成后由 UI 调 [injectJwt]。
  String? _jwt;

  /// 注入 z.ai JWT（Antigravity 式 Custom Tabs OAuth 完成后调用）。
  void injectJwt(String jwt) => _jwt = jwt;

  @override
  Future<AuthResult> completeExternalLogin(Map<String, String> callbackParams) async {
    final jwt = callbackParams['jwt'];
    if (jwt == null || jwt.isEmpty) {
      return const AuthResult(false, error: '回调缺 jwt 参数');
    }
    injectJwt(jwt);
    final active = _activeDevice();
    if (active == null) return const AuthResult(false, error: '无已配对设备');
    final sid = await _vault?.readSecret('zcode/${active.deviceId}', 'sid');
    if (sid == null) return const AuthResult(false, error: '已配对设备缺 sid 凭据');
    final url = Uri.parse('https://zcode.z.ai/remote/v4?sid=$sid&mid=oauth');
    return loginFromUrl(url);
  }

  ZcodeDeviceMeta? _activeDevice() => _activeDeviceId == null
      ? null
      : _devices[_activeDeviceId!];

  @override
  Future<void> restoreOnBoot() async {
    final vault = _vault;
    if (vault == null || _activeDeviceId == null) return;
    final ns = 'zcode/$_activeDeviceId';
    final sid = await vault.readSecret(ns, 'sid');
    if (sid == null) return;
    _setStatus(const AdapterStatus(
        auth: AuthState.authenticating,
        link: LinkState.connecting,
        detail: '正在静默恢复 ZCode 配对…'));
    try {
      final relay = _relayOf(tryParsePairUrl('https://zcode.z.ai/remote/v4?sid=x&mid=y')!);
      _wireRelay(relay);
      await relay.connect(sid);
      final ok = relay.state == RelayState.paired;
      _setStatus(AdapterStatus(
        auth: ok ? AuthState.authenticated : AuthState.expired,
        link: ok ? LinkState.connected : LinkState.disconnected,
        lastConnectedAt: ok ? DateTime.now() : null,
        detail: ok ? '已恢复配对' : '配对失效（KICKED/401），请在桌面端重新生成二维码',
      ));
    } catch (e) {
      _logLine('restore failed: $e');
      _setStatus(AdapterStatus(
          auth: AuthState.failed,
          link: LinkState.disconnected,
          detail: '恢复失败：$e'));
    }
  }

  void _wireRelay(ZcodeRelayV2Client relay) {
    _frameSub?.cancel();
    _stateSub?.cancel();
    _frameSub = relay.frames.listen((f) {
      if (_disposed) return;
      try {
        _onRelayFrame(f);
      } catch (e) {
        _logLine('frame error: $e');
      }
    });
    _stateSub = relay.stateStream.listen((s) {
      if (_disposed) return;
      _logLine('relay state → $s');
      final cur = _statusN.value;
      switch (s) {
        case RelayState.paired:
          _setStatus(cur.copyWith(
              link: LinkState.connected, detail: '已连接 relay'));
        case RelayState.waitingPair:
          _setStatus(cur.copyWith(
              link: LinkState.connecting, detail: '等待桌面端确认配对…'));
        case RelayState.kicked:
          _setStatus(cur.copyWith(
              auth: AuthState.expired,
              link: LinkState.disconnected,
              clearDetail: true,
              detail: '会话被顶替（KICKED）——请重新扫码'));
        case RelayState.authRequired:
          _setStatus(cur.copyWith(
              auth: AuthState.expired,
              link: LinkState.disconnected,
              clearDetail: true,
              detail: '需要 z.ai 登录'));
        case RelayState.reconnecting:
          _setStatus(cur.copyWith(link: LinkState.reconnecting));
        case RelayState.connecting:
          _setStatus(cur.copyWith(link: LinkState.connecting));
        case RelayState.disconnected:
          _setStatus(cur.copyWith(link: LinkState.disconnected));
      }
    });
  }

  /// 入站 data 帧 → 统一事件（有 ground truth 的部分）。
  void _onRelayFrame(RelayFrame f) {
    switch (f.type) {
      case 'pair_status_ack':
      case 'auth_ack':
        break;
      case 'data':
        final payload = f.payload;
        if (payload == null) return;
        final zt = payload['zcode_type']?.toString() ?? '';
        if (zt == 'workspace-list-response' || zt == 'workspace-list-updated') {
          _logLine('$zt (${payload['workspaces']?.toString().length ?? 0}B)');
        } else if (zt == 'sessions-index') {
          _onSessionsIndex(payload);
        } else if (zt == 'notification') {
          _onNotificationPush(payload);
        } else {
          _logLine('data zcode_type=$zt（Layer2/4 传输 Phase 3 接通）');
        }
      case 'error':
        break; // 已由 state 投影处理
      default:
        _logLine('frame ${f.type}');
    }
  }

  /// 会话索引（文档字段：sessionId,title,phase,lastAssistantPreview,lastActivityAt）。
  void _onSessionsIndex(Map<String, dynamic> payload) {
    final sessions = payload['sessions'];
    if (sessions is! List) return;
    for (final s in sessions) {
      if (s is! Map<String, dynamic>) continue;
      final id = s['sessionId']?.toString() ?? '';
      if (id.isEmpty) continue;
      _sessionRows[id] = ZcodeSessionRow(
        sessionId: id,
        title: s['title']?.toString() ?? '(未命名会话)',
        phase: s['phase']?.toString() ?? 'unknown',
        lastPreview: s['lastAssistantPreview']?.toString(),
        lastActivityAt: DateTime.tryParse(s['lastActivityAt']?.toString() ?? '') ??
            DateTime.now(),
      );
      _eventsController.add(SessionStateEvent(id,
          status: _phaseStatus(s['phase']?.toString()),
          title: s['title']?.toString(),
          lastActiveAt: DateTime.now()));
    }
  }

  SessionStatus _phaseStatus(String? phase) => switch (phase) {
        'running' || 'busy' => SessionStatus.running,
        'waiting-approval' || 'waitingApproval' => SessionStatus.waitingApproval,
        'completed' => SessionStatus.completed,
        'error' => SessionStatus.error,
        'cancelled' => SessionStatus.cancelled,
        _ => SessionStatus.unknown,
      };

  /// 推送帧（asar schema：kind: question|approval|plan|task_completed|task_failed，
  /// state: open|resolved，workspace_id/session_id/run_id/interaction_id）。
  void _onNotificationPush(Map<String, dynamic> payload) {
    final kind = payload['kind']?.toString() ?? '';
    final sid = payload['session_id']?.toString() ?? '';
    final interactionId = payload['interaction_id']?.toString() ?? payload['event_id']?.toString() ?? '';
    final state = payload['state']?.toString() ?? 'open';
    if (state != 'open') return; // resolved 的历史推送不外发
    final title = payload['session_title']?.toString() ?? 'ZCode 请求确认';
    switch (kind) {
      case 'approval':
        _eventsController.add(ApprovalRequestEvent(
          sid,
          requestId: interactionId,
          title: title,
          body: '桌面端请求批准一个操作',
          risk: ApprovalRisk.medium,
          options: const [
            ApprovalOption(optionId: 'allow', label: '允许', kind: ApprovalKind.allowOnce),
            ApprovalOption(optionId: 'deny', label: '拒绝', kind: ApprovalKind.deny),
          ],
        ));
      case 'question':
        _eventsController.add(QuestionRequestEvent(sid,
            requestId: interactionId, prompt: title));
      case 'task_completed':
        _eventsController.add(SessionStateEvent(sid,
            status: SessionStatus.completed, title: title, lastActiveAt: DateTime.now()));
      case 'task_failed':
        _eventsController.add(SessionStateEvent(sid,
            status: SessionStatus.error, title: title, lastActiveAt: DateTime.now()));
      default:
        _logLine('notification kind=$kind');
    }
  }

  // ---- 会话 ----

  @override
  Future<List<AgentSessionSummary>> listSessions() async => [
        for (final r in _sessionRows.values)
          AgentSessionSummary(
            platform: platform,
            sessionId: r.sessionId,
            title: r.title,
            subtitle: r.lastPreview,
            status: _phaseStatus(r.phase),
            lastActiveAt: r.lastActivityAt,
            running: r.phase == 'running' || r.phase == 'busy',
          ),
      ];

  @override
  Future<void> openSession(String sessionId) async {
    // TODO(ground-truth): Conversation V4 subscribe 走 rpc-frame + IPC 二进制，
    // Phase 3 按 asar 实编解码后接通；当前订阅仅记录。
    _logLine('openSession($sessionId) → ConversationV4Transport 未接通（占位）');
  }

  @override
  Future<void> closeSession(String sessionId) async {}

  @override
  Future<List<AgentTurn>> history(String sessionId, {int limit = 100}) async =>
      const []; // Conversation V4 snapshot rows，Phase 3 接通

  @override
  Future<void> sendMessage(String sessionId, String text,
      {List<PendingAttachment>? attachments}) async {
    throw UnimplementedError(
        'Conversation V4 sendText 需 rpc-frame 传输（Phase 3，asar 有完整常量）');
  }

  @override
  Future<void> queueMessage(String sessionId, String text) => sendMessage(sessionId, text);

  @override
  Future<void> interrupt(String sessionId) async {
    _logLine('interrupt → ConversationV4 stop{}（Phase 3 接通）');
  }

  @override
  Future<void> respondApproval(String requestId, ApprovalOption decision) async {
    // resolveInteraction envelope 已文档化（asar/CAS），传输层 Phase 3 接通前
    // 以 data{payload} 直发尽力投递：
    _relay?.sendData({
      'zcode_type': 'interaction-resolve',
      'interactionId': requestId,
      'answer': {'optionId': decision.optionId},
    });
  }

  @override
  Future<void> answerQuestion(String requestId, String text) async {
    _relay?.sendData({
      'zcode_type': 'interaction-resolve',
      'interactionId': requestId,
      'answer': {'freeText': text},
    });
  }

  @override
  Future<void> switchModel(String sessionId,
      {String? provider, String? model, String? thought}) async {
    // switchModelConfig envelope 已文档化；传输层 Phase 3 接通
    _logLine('switchModel(provider=$provider model=$model thought=$thought) 占位');
  }

  // ---- 设备 ----

  @override
  Future<List<PairedDevice>> listDevices() async => [
        for (final d in _devices.values)
          PairedDevice(
            id: d.deviceId,
            platform: platform,
            label: d.label,
            addedAt: DateTime.now(),
            lastConnectedAt:
                d.deviceId == _activeDeviceId && _statusN.value.lastConnectedAt != null
                    ? _statusN.value.lastConnectedAt
                    : null,
            credentialInvalid: _statusN.value.auth == AuthState.expired,
          ),
      ];

  @override
  Future<void> renameDevice(String deviceId, String label) async {
    final vault = _vault;
    await vault?.writeSecret('zcode/$deviceId', 'label', label);
    final d = _devices[deviceId];
    if (d != null) _devices[deviceId] = ZcodeDeviceMeta(deviceId: d.deviceId, label: label, host: d.host);
  }

  @override
  Future<void> switchDevice(String deviceId) async {
    if (_activeDeviceId == deviceId) return;
    final vault = _vault;
    if (vault == null) return;
    await _relay?.disconnect();
    final ns = 'zcode/$deviceId';
    final sid = await vault.readSecret(ns, 'sid');
    if (sid == null) {
      _logLine('switchDevice($deviceId): 无凭据');
      return;
    }
    _activeDeviceId = deviceId;
    final relay = _relayOf(tryParsePairUrl('https://zcode.z.ai/remote/v4?sid=x&mid=y')!);
    _wireRelay(relay);
    await relay.connect(sid);
  }

  @override
  Future<void> forgetDevice(String deviceId) async {
    await _vault?.deleteNamespace('zcode/$deviceId');
    _devices.remove(deviceId);
    if (_activeDeviceId == deviceId) {
      _activeDeviceId = null;
      await _relay?.disconnect();
      _setStatus(const AdapterStatus(
          auth: AuthState.unauthenticated, link: LinkState.disconnected));
    }
  }

  @override
  Future<void> disconnect() async => _relay?.disconnect();

  @override
  Future<void> logout({bool wipeCredentials = true}) async {
    await _relay?.disconnect();
    if (wipeCredentials && _activeDeviceId != null) {
      await forgetDevice(_activeDeviceId!);
    }
    _sessionRows.clear();
    _setStatus(const AdapterStatus(
        auth: AuthState.unauthenticated, link: LinkState.disconnected));
  }

  List<String> debugLog() => List.unmodifiable(_logLines);

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _frameSub?.cancel();
    await _stateSub?.cancel();
    await _relay?.dispose();
    _statusN.dispose();
    await _eventsController.close();
    super.dispose();
  }
}

/// terminal JWT 注入包装（loginFromUrl 内部使用）。
class _JwtInjectionProvider implements TerminalTokenProvider {
  _JwtInjectionProvider(this._adapter);
  final ZcodeAdapter _adapter;

  @override
  Future<String> fetchToken(String apiOrigin) async {
    final jwt = _adapter._jwt;
    if (jwt == null || jwt.isEmpty) {
      throw RelayAuthRequired('尚未注入 z.ai JWT（OAuth 人工步骤）');
    }
    return StaticJwtTokenProvider(jwt).fetchToken(apiOrigin);
  }
}

class ZcodeDeviceMeta {
  const ZcodeDeviceMeta({
    required this.deviceId,
    required this.label,
    this.host,
  });
  final String deviceId;
  final String label;
  final String? host;
}

class ZcodeSessionRow {
  const ZcodeSessionRow({
    required this.sessionId,
    required this.title,
    required this.phase,
    required this.lastActivityAt,
    this.lastPreview,
  });
  final String sessionId;
  final String title;
  final String phase;
  final String? lastPreview;
  final DateTime lastActivityAt;
}

/// Conversation V4 传输占位接口 —— Phase 3 实现 rpc-frame 分片 + IPC 二进制后接入。
/// （常量已有 ground truth：512KB/片、16MB 上限、64 片、CRC32、必须回 rpc-frame-ack。）
abstract class ConversationV4Transport {
  Future<void> subscribe(String sessionId);
  Future<void> sendText(String sessionId, String text);
  Future<void> stop(String sessionId);
  Future<void> resolveInteraction(String interactionId, Map<String, dynamic> answer);
  Stream<Map<String, dynamic>> get conversationFrames;
}
