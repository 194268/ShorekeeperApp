import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:dsh_client/dsh_client.dart';

/// DSH 适配器 —— dsh_client 协议包到统一事件流的投影。
///
/// 事件来源三路：
/// ① `$events` 流：ready/emit/waterfall（审批走 waterfall，`$events/result` 应答）
/// ② `session/follow` 流：snapshot 开场 + event 帧（assistant/message 等）
/// ③ `session/control` 流：控制基线（权限/队列，未知形状先记录不崩溃）
class DshAdapter extends ChangeNotifier implements AgentAdapter {
  DshAdapter();

  final _statusN = ValueNotifier<AdapterStatus>(const AdapterStatus());
  final _eventsController = StreamController<AgentEvent>.broadcast();
  final _logLines = <String>[];

  DshClient? _client;
  CredentialVault? _vault;
  AdapterLog? _log;
  Timer? _reconnectTimer;
  int _backoffMs = 500;
  bool _disposed = false;
  bool _userDisconnected = false;

  String? _baseUrl;
  String? _deviceId;
  final Map<String, StreamSubscription<Object?>> _followSubs = {};

  /// mux/事件流监听（登录/每次重连重挂前先取消旧订阅 —— 复测修复：
  /// 旧实现每轮重连都叠加新监听不取消旧的，socket 一抖多次触发重连 →
  /// 「已连接/连接中反复横跳」）。
  StreamSubscription<DshEventFrame>? _eventsSub;
  StreamSubscription<MuxServerFrame>? _muxSub;
  bool _streamsWired = false;

  /// 状态迟滞：连接成功后短暂抖动不回退为「重连中」（真机复测修复横跳）。
  Timer? _downgradeTimer;
  static const _hysteresis = Duration(milliseconds: 2500);

  static const _namespacePrefix = 'dsh';


  @override
  AgentPlatform get platform => AgentPlatform.dsh;

  @override
  ValueListenable<AdapterStatus> get status => _statusN;

  @override
  Stream<AgentEvent> get events => _eventsController.stream;

  bool get hasDevice => _baseUrl != null;

  /// 当前已登录的协议客户端（DSH 平台 UI 的状态层经此直接调用对齐 API）；未连接 = null。
  DshClient? get client => _client;

  // ---- 基础设施 ----

  void _logLine(String m) {
    _logLines.add('${DateTime.now().toIso8601String()} $m');
    if (_logLines.length > 500) _logLines.removeRange(0, 100);
    _log?.line('dsh', m);
  }

  void _setStatus(AdapterStatus s) {
    // 迟滞闸门：连接态 → 非连接态的降级延迟 2.5s 生效；期间若重新连上则取消降级。
    // （真机复测修复：mux 心跳抖动导致「已连接/连接中」反复横跳）
    final wasUp = _statusN.value.link == LinkState.connected;
    final nowUp = s.link == LinkState.connected;
    // 用户主动断开/登出/失败态立即生效，不做迟滞
    final explicit = _userDisconnected ||
        s.auth == AuthState.unauthenticated ||
        s.auth == AuthState.failed ||
        s.auth == AuthState.expired;
    if (wasUp && !nowUp && !explicit) {
      _downgradeTimer?.cancel();
      _downgradeTimer = Timer(_hysteresis, () {
        _downgradeTimer = null;
        _statusN.value = s;
        notifyListeners();
      });
      // 已记录最近一次连接成功时间没变（detail 立即更新展示文字，不延迟）
      _logLine('status downgrade deferred (${s.link}: ${s.detail})');
      return;
    }
    if (nowUp) _downgradeTimer?.cancel();
    _downgradeTimer = null;
    _statusN.value = s;
    notifyListeners();
  }

  // ---- 接入地址（只需 base URL，如 http://100.102.28.66:3081；无需 token） ----

  /// 默认接入地址（dshgo 网关，Tailscale 内网）。首次进入 DSH 的预填值。
  static const defaultEndpoint = 'http://100.102.28.66:3081';

  /// 固定设备命名空间（DSH 单实例）：`dsh/primary`。
  static const primaryDeviceId = 'primary';

  String get _ns => '$_namespacePrefix/$_deviceId';

  /// 已保存的接入地址（密文册回读；未设置 = null）。
  Future<String?> get endpoint async {
    final vault = _vault;
    if (vault == null || _deviceId == null) return null;
    return vault.readSecret(_ns, 'baseUrl');
  }

  /// 当前进程内已连接的接入地址（未连接 = null）。
  String? get currentEndpoint => _baseUrl;

  @override
  Future<void> init(CredentialVault vault, AdapterLog log) async {
    _vault = vault;
    _log = log;
    // 采用已存的设备命名空间（兼容旧 id），否则用固定 primary
    final namespaces = await vault.namespaces();
    final existing = namespaces.where((n) => n.startsWith('$_namespacePrefix/')).toList();
    _deviceId = existing.isEmpty ? primaryDeviceId : existing.first.split('/').last;
    await _migrateLegacyLongTermUrl();
    _baseUrl = await endpoint;
    _logLine('adapter init (endpoint=${_baseUrl ?? "unset"})');
  }

  /// 迁移：旧版「长期 URL」（dsh-longterm/url，可能带 ?token=）→ 接入地址（剥离 token）。
  Future<void> _migrateLegacyLongTermUrl() async {
    final vault = _vault;
    if (vault == null) return;
    final legacyNs = legacyLongTermNs;
    final legacy = await vault.readSecret(legacyNs, 'url');
    if (legacy != null && legacy.isNotEmpty) {
      final launch = DshLaunchUrl.tryParse(legacy);
      if (launch != null && await endpoint == null) {
        await vault.writeSecret(_ns, 'baseUrl', launch.baseUrlString);
      }
    }
    // 无论成败都清掉旧密钥（token 不再需要持久化）
    await vault.deleteNamespace(legacyNs);
  }

  static const legacyLongTermNs = 'dsh-longterm';

  // ---- 认证（连接） ----

  @override
  Future<AuthResult> loginFromUrl(Uri url, {String? label}) => connect(url.toString(), label: label);

  /// 用接入地址连接（用户只填 base URL）。成功后该地址成为默认地址，持久化。
  Future<AuthResult> connect(String rawAddress, {String? label}) async {
    final vault = _vault;
    if (vault == null) return const AuthResult(false, error: 'adapter not initialized');
    final launch = DshLaunchUrl.tryParse(rawAddress);
    if (launch == null) {
      return const AuthResult(false, error: '地址格式不对（示例：http://100.102.28.66:3081）');
    }
    _setStatus(AdapterStatus(
        auth: AuthState.authenticating,
        link: LinkState.connecting,
        detail: '正在连接 ${launch.authority}…'));
    final r = await _connectWithLaunch(launch, label: label);
    return r;
  }

  /// 连接核心（首次连接与重连共用）：登录（网关自动鉴权 / 直连 token）→ 流 → 探活。
  Future<AuthResult> _connectWithLaunch(DshLaunchUrl launch, {String? label}) async {
    try {
      await _teardownClient();
      final client = _client ??= DshClient(
          config: DshClientConfig(baseUrl: launch.base));
      await client.login(launch);
      await client.connectStreams();
      final ok = await client.probe();
      if (!ok) throw Exception('session/list probe failed');
      _baseUrl = launch.baseUrlString;
      await _persistCredentials();
      _wireEventStreams();
      _backoffMs = 500;
      _setStatus(AdapterStatus(
        auth: AuthState.authenticated,
        link: LinkState.connected,
        lastConnectedAt: DateTime.now(),
        detail: '已连接 ${launch.authority}',
      ));
      return AuthResult(true,
          device: PairedDevice(
            id: _deviceId!,
            platform: platform,
            label: label ?? launch.authority,
            addedAt: DateTime.now(),
            lastConnectedAt: DateTime.now(),
          ));
    } on DshAuthException catch (e) {
      _logLine('auth failed: $e');
      _setStatus(AdapterStatus(
          auth: AuthState.failed,
          link: LinkState.disconnected,
          detail: launch.hasToken
              ? 'token 已失效（DSH 重启会换代）——改用网关地址 http://<主机>:3081 可免 token'
              : '该地址没有网关自动鉴权（需要 dshgo），或 dshgo 未启动'));
      return AuthResult(false, error: e.message);
    } catch (e) {
      _logLine('connect failed: $e');
      _setStatus(AdapterStatus(
          auth: AuthState.failed, link: LinkState.disconnected,
          detail: '连不上 ${launch.authority}（Tailscale 未连或 dshgo 未启动）'));
      return AuthResult(false, error: e.toString());
    }
  }

  Future<void> _teardownClient() async {
    final client = _client;
    _client = null;
    if (client == null) return;
    for (final s in _followSubs.values) {
      await s.cancel();
    }
    _followSubs.clear();
    try {
      await client.dispose();
    } catch (_) {}
  }

  @override
  Future<AuthResult> completeExternalLogin(Map<String, String> callbackParams) async =>
      const AuthResult(false, error: 'DSH 不使用外部浏览器登录');

  Future<void> _persistCredentials() async {
    final vault = _vault;
    final client = _client;
    if (vault == null || client == null || !client.hasAuth) return;
    await vault.writeSecret(_ns, 'baseUrl', _baseUrl!);
    await vault.writeSecret(_ns, 'cookieName', client.auth!.cookieName);
    await vault.writeSecret(_ns, 'cookieValue', client.auth!.cookieValue);
  }

  /// 清除接入地址与凭据（忘记该 DSH）。
  Future<void> forgetEndpoint() async {
    await _teardownClient();
    if (_deviceId != null) await _vault?.deleteNamespace(_ns);
    _baseUrl = null;
    _setStatus(const AdapterStatus(
        auth: AuthState.unauthenticated, link: LinkState.disconnected));
  }

  /// 用已保存地址立即（重）连；未保存时用 [fallback]（默认网关地址）。
  Future<AuthResult> connectStored({String? fallback = defaultEndpoint}) async {
    final stored = await endpoint;
    return connect(stored ?? fallback ?? '');
  }

  @override
  Future<void> restoreOnBoot() async {
    final stored = await endpoint;
    if (stored == null || stored.isEmpty) {
      _logLine('restore: no endpoint saved');
      _setStatus(const AdapterStatus());
      return;
    }
    final launch = DshLaunchUrl.tryParse(stored);
    if (launch == null) {
      _setStatus(const AdapterStatus(
          auth: AuthState.failed, detail: '已存接入地址无法解析，请重新设置'));
      return;
    }
    _baseUrl = launch.baseUrlString;
    _setStatus(AdapterStatus(
        auth: AuthState.authenticating,
        link: LinkState.connecting,
        detail: '正在连接 ${launch.authority}…'));
    // 快路径：已存 cookie 直接探活；失败（过期/换代/网络）→ 重新登录
    if (await _tryStoredCookie(launch)) return;
    await _connectWithLaunch(launch);
  }

  /// 已存 cookie 快路径。任何异常都返回 false 交给重新登录。
  Future<bool> _tryStoredCookie(DshLaunchUrl launch) async {
    final vault = _vault;
    if (vault == null) return false;
    final cookieName = await vault.readSecret(_ns, 'cookieName');
    final cookieValue = await vault.readSecret(_ns, 'cookieValue');
    if (cookieName == null || cookieValue == null) return false;
    try {
      await _teardownClient();
      final client = _client ??= DshClient(
          config: DshClientConfig(baseUrl: launch.base));
      client.attachCookie(DshAuthSession(cookieName: cookieName, cookieValue: cookieValue));
      await client.connectStreams().timeout(const Duration(seconds: 8));
      final ok = await client.probe().timeout(const Duration(seconds: 8));
      if (!ok) return false;
      _wireEventStreams();
      _backoffMs = 500;
      _setStatus(AdapterStatus(
        auth: AuthState.authenticated,
        link: LinkState.connected,
        lastConnectedAt: DateTime.now(),
        detail: '已连接 ${launch.authority}',
      ));
      return true;
    } catch (e) {
      _logLine('stored cookie fast-path failed: $e');
      return false;
    }
  }


  /// 把 mux 帧路由进统一事件流（幂等：重挂前先取消旧订阅，防监听叠加）。
  void _wireEventStreams() {
    final client = _client;
    if (client == null) return;
    if (_streamsWired && identical(client, _wiredClient)) return;
    _unwireEventStreams();
    _wiredClient = client;
    _streamsWired = true;
    _eventsSub = client.events.listen((frame) {
      if (_disposed) return;
      try {
        _onEventFrame(frame);
      } catch (e) {
        _logLine('event frame parse error: $e');
      }
    }, onError: (Object e) {
      _logLine('events stream error: $e');
      _scheduleReconnect();
    });
    _muxSub = client.mux.frames.listen((f) {
      if (f.type == 'socket-closed') {
        _logLine('mux socket closed');
        _scheduleReconnect();
      }
    });
  }

  void _unwireEventStreams() {
    _eventsSub?.cancel();
    _eventsSub = null;
    _muxSub?.cancel();
    _muxSub = null;
    _streamsWired = false;
    _wiredClient = null;
  }

  DshClient? _wiredClient;

  /// waterfall / emit → 统一事件。
  void _onEventFrame(DshEventFrame frame) {
    switch (frame.type) {
      case 'waterfall':
        final event = frame.event ?? '';
        final requestId = frame.eventId ?? '';
        if (event.contains('approval')) {
          final req = frame.request ?? const {};
          final (title, body, risk) = _approvalTextOf(req);
          _eventsController.add(ApprovalRequestEvent(
            _currentSessionId ?? '',
            requestId: requestId,
            title: title,
            body: body,
            risk: risk,
            options: const [
              ApprovalOption(optionId: 'allow', label: '允许', kind: ApprovalKind.allowOnce),
              ApprovalOption(optionId: 'always', label: '始终允许', kind: ApprovalKind.allowAlways),
              ApprovalOption(optionId: 'deny', label: '拒绝', kind: ApprovalKind.deny),
            ],
          ));
        } else if (event.contains('question')) {
          _eventsController.add(QuestionRequestEvent(
            _currentSessionId ?? '',
            requestId: frame.eventId ?? '',
            prompt: _stringify(frame.request),
          ));
        } else {
          _logLine('unknown waterfall event: $event');
        }
      case 'cancel':
        _logLine('waterfall cancelled: ${frame.eventId}');
      case 'emit':
        final event = frame.event ?? '';
        if (event.startsWith('api-session/')) {
          _onSessionListEvent(event, frame.args);
        } else {
          _logLine('emit ${frame.event}');
        }
      default:
        _logLine('unknown event frame type: ${frame.type}');
    }
  }

  String? _currentSessionId;

  (String, String, ApprovalRisk) _approvalTextOf(Map<String, dynamic> req) {
    // 防御式解析：approval/request 的精确载荷形状留待实测补全
    final call = req['call'];
    String title = '工具调用请求';
    String body = _stringify(req.isEmpty ? call : req);
    ApprovalRisk risk = ApprovalRisk.medium;
    if (call is Map<String, dynamic>) {
      final name = call['name']?.toString();
      if (name != null && name.isNotEmpty) {
        title = '调用 $name';
        risk = _riskOf(name);
        final args = call['arguments'];
        if (args != null) body = _stringify(args);
      }
    }
    return (title, body, risk);
  }

  ApprovalRisk _riskOf(String toolName) {
    final n = toolName.toLowerCase();
    if (n.contains('bash') || n.contains('pwsh') || n.contains('exec') || n.contains('terminal')) {
      return ApprovalRisk.high;
    }
    if (n.contains('file') || n.contains('write') || n.contains('edit') || n.contains('fs')) {
      return ApprovalRisk.medium;
    }
    return ApprovalRisk.low;
  }

  String _stringify(Object? o) {
    try {
      final s = const JsonEncoder.withIndent('  ').convert(o);
      return s.length > 600 ? '${s.substring(0, 600)}…' : s;
    } catch (_) {
      return o?.toString() ?? '';
    }
  }

  void _onSessionListEvent(String event, List<Object?>? args) {
    if (args == null || args.isEmpty) return;
    final row = args.first;
    if (row is! Map<String, dynamic>) return;
    final sessionId = row['sessionId']?.toString() ?? '';
    final title = DshSessionRow(row).title;
    if (title != null && title.isNotEmpty) _sessionTitles[sessionId] = title;
    final running = row['running'] == true;
    final status = running ? SessionStatus.running : SessionStatus.unknown;
    _eventsController.add(SessionStateEvent(sessionId,
        status: status, title: title, lastActiveAt: DateTime.now()));
    _logLine('$event $sessionId running=$running');
  }

  // ---- 重连 ----

  void _scheduleReconnect() {
    if (_disposed || _userDisconnected || _client == null) return;
    _setStatus(_statusN.value.copyWith(
      link: LinkState.reconnecting,
      detail: '重连中（退避 ${_backoffMs}ms）',
    ));
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(milliseconds: _backoffMs), () async {
      _backoffMs = (_backoffMs * 2).clamp(500, 10000);
      try {
        await _client?.mux.reconnect();
        await _client?.connectStreams();
        final ok = await _client?.probe() ?? false;
        if (ok) {
          _backoffMs = 500;
          _setStatus(AdapterStatus(
            auth: AuthState.authenticated,
            link: LinkState.connected,
            lastConnectedAt: DateTime.now(),
            detail: '已重连',
          ));
        } else {
          _scheduleReconnect();
        }
      } catch (e) {
        _logLine('reconnect failed: $e');
        _scheduleReconnect();
      }
    });
  }

  @override
  Future<void> disconnect() async {
    _userDisconnected = true;
    _reconnectTimer?.cancel();
    _downgradeTimer?.cancel();
    _downgradeTimer = null;
    _unwireEventStreams();
    for (final s in _followSubs.values) {
      await s.cancel();
    }
    _followSubs.clear();
    await _client?.mux.dispose();
    _setStatus(_statusN.value.copyWith(link: LinkState.disconnected, detail: '已断开'));
  }

  // ---- 会话 ----

  /// 会话标题缓存（turn/end 完成提醒的标题来源；列表/事件到达时刷新）。
  final Map<String, String> _sessionTitles = {};

  @override
  Future<List<AgentSessionSummary>> listSessions() async {
    final client = _client;
    if (client == null || !client.hasAuth) return const [];
    final rows = await client.listSessions();
    for (final r in rows) {
      if (r.title != null && r.title!.isNotEmpty) {
        _sessionTitles[r.sessionId] = r.title!;
      }
    }
    return [
      for (final r in rows)
        if (!r.blank)
          AgentSessionSummary(
            platform: platform,
            sessionId: r.sessionId,
            title: r.title ?? '(未命名会话)',
            subtitle: r.cwd,
            status: r.running ? SessionStatus.running : SessionStatus.unknown,
            lastActiveAt: r.updatedAt ?? DateTime.now(),
            running: r.running,
          ),
    ];
  }

  @override
  Future<void> openSession(String sessionId) async {
    final client = _client;
    if (client == null) return;
    _currentSessionId = sessionId;
    await _followSubs[sessionId]?.cancel();
    _followSubs[sessionId] = client.followSession(sessionId).listen((value) {
      _onFollowValue(sessionId, value);
    }, onError: (Object e) => _logLine('follow error: $e'));
  }

  /// follow 帧投影：snapshot 开场 + event 帧。
  void _onFollowValue(String sessionId, Object? value) {
    if (value is! Map<String, dynamic>) return;
    final type = value['type'];
    if (type == 'snapshot') {
      final cursor = value['cursor'];
      _logLine('follow snapshot cursor=$cursor');
      _eventsController.add(SessionStateEvent(sessionId, status: SessionStatus.unknown));
    } else if (type == 'event') {
      final ev = value['event'];
      if (ev is! Map<String, dynamic>) return;
      _onSessionLogEvent(sessionId, ev);
    }
  }

  void _onSessionLogEvent(String sessionId, Map<String, dynamic> ev) {
    final evType = ev['type']?.toString() ?? '';
    final data = ev['data'];
    switch (evType) {
      case 'assistant/message':
        final msg = data is Map<String, dynamic> ? data['message'] : null;
        final text = _textOfMessageBlocks(msg);
        if (text.isNotEmpty) {
          _eventsController.add(TextDelta(sessionId, text));
        }
      case 'user/message':
        _eventsController.add(SessionStateEvent(sessionId, status: SessionStatus.running));
      case 'turn/end':
        // 复测 #13：回合终态是**确定性**的完成信号（引擎事件 turn/end 带
        // reason.kind: completed|aborted|error）。旧实现只靠 3.5s 文本空闲
        // 猜完成 —— 回合中工具调用一超过 3.5s 就误报「回复完成」。
        // 这里映射为统一 SessionStateEvent，空闲判据降级为兜底（见
        // CompletionNotify：见过 turn/end 的会话不再走空闲猜测）。
        final reason = () {
          if (data is Map<String, dynamic>) {
            final r = data['reason'];
            if (r is Map<String, dynamic>) return r['kind']?.toString() ?? '';
            if (r is String) return r;
            return data['kind']?.toString() ?? '';
          }
          return '';
        }().toLowerCase();
        final status = switch (reason) {
          'aborted' || 'cancelled' || 'interrupted' => SessionStatus.cancelled,
          'error' || 'failed' => SessionStatus.error,
          _ => SessionStatus.completed,
        };
        _eventsController.add(SessionStateEvent(sessionId,
            status: status,
            title: _sessionTitles[sessionId],
            lastActiveAt: DateTime.now()));
      case 'session/end-seed':
      case 'session/start':
        break; // 元事件不外发
      default:
        _logLine('session event $evType');
    }
  }

  String _textOfMessageBlocks(Object? msg) {
    if (msg is! Map<String, dynamic>) return '';
    final blocks = msg['content'];
    if (blocks is! List) return '';
    final buf = StringBuffer();
    for (final b in blocks) {
      if (b is Map<String, dynamic> && b['type'] == 'text') {
        buf.write(b['text']?.toString() ?? '');
      }
    }
    return buf.toString();
  }

  @override
  Future<void> closeSession(String sessionId) async {
    await _followSubs.remove(sessionId)?.cancel();
  }

  @override
  Future<List<AgentTurn>> history(String sessionId, {int limit = 100}) async {
    final client = _client;
    if (client == null) return const [];
    final rows = await client.listSessions();
    final asOf = rows.where((r) => r.sessionId == sessionId).firstOrNull?.asOfSeq;
    final turns = await client.historyPage(sessionId,
        throughSeq: asOf ?? 0, maxMessages: limit);
    return [
      for (final t in turns) ...[
        if (t.prompt.isNotEmpty)
          AgentTurn(role: 'user', text: t.prompt),
        if (t.response.isNotEmpty)
          AgentTurn(
            role: 'assistant',
            text: t.response,
            toolCalls: [
              for (final n in t.toolNames) AgentToolCall(callId: '', toolName: n),
            ],
          ),
      ],
    ];
  }

  @override
  Future<void> sendMessage(String sessionId, String text,
      {List<PendingAttachment>? attachments}) async {
    final client = _client;
    if (client == null) throw StateError('not connected');
    await client.prompt(sessionId, text);
  }

  @override
  Future<void> queueMessage(String sessionId, String text) =>
      sendMessage(sessionId, text); // DSH queue/steer 都走 session/prompt

  @override
  Future<void> interrupt(String sessionId) async {
    final client = _client;
    if (client == null) return;
    await client.cancel(sessionId);
  }

  @override
  Future<void> respondApproval(String requestId, ApprovalOption decision) async {
    final client = _client;
    if (client == null) return;
    final outcome = switch (decision.kind) {
      ApprovalKind.deny => DshEventOutcome.rejected,
      _ => DshEventOutcome.result,
    };
    await client.resolveEvent(requestId, outcome,
        result: decision.optionId == 'always' ? {'policy': 'always'} : null);
  }

  /// 结构化问答（schema 源码级确认）：批次须点名该 callId 的每个问题。
  /// 问题清单来自 `session/projections` → `values.userQuestions.active`；自由文本落在 `custom`。
  @override
  Future<void> answerQuestion(String requestId, String text) async {
    final client = _client;
    if (client == null) return;
    final sessionId = _currentSessionId;
    if (sessionId == null) throw StateError('没有打开的会话，无法回答问题');
    final proj = await client.projections(sessionId);
    final values = proj?['values'];
    final uq = values is Map<String, dynamic> ? values['userQuestions'] : null;
    final active = uq is Map<String, dynamic> ? uq['active'] : null;
    Map<String, dynamic>? batch;
    if (active is List) {
      for (final a in active) {
        if (a is Map<String, dynamic> && a['callId'] == requestId) {
          batch = a;
          break;
        }
      }
    }
    final questions = batch?['questions'];
    if (questions is! List || questions.isEmpty) {
      throw StateError('该问题已不在等待状态（或尚未同步到本机）');
    }
    await client.answerUserQuestions(requestId, [
      for (final q in questions)
        {
          'id': q['id']?.toString() ?? '',
          'selected': const <String>[],
          'custom': text,
        },
    ]);
  }

  @override
  Future<void> switchModel(String sessionId,
      {String? provider, String? model, String? thought}) async {
    _logLine('switchModel not yet wired (provider=$provider model=$model)');
  }

  // ---- 设备 ----

  @override
  Future<List<PairedDevice>> listDevices() async {
    final vault = _vault;
    if (vault == null || !hasDevice) return const [];
    return [
      PairedDevice(
        id: _deviceId!,
        platform: platform,
        label: _baseUrl?.replaceFirst(RegExp(r'^https?://'), '') ?? 'DSH',
        addedAt: DateTime.now(),
        lastConnectedAt: _statusN.value.lastConnectedAt,
        credentialInvalid:
            _statusN.value.auth == AuthState.expired,
      ),
    ];
  }

  @override
  Future<void> renameDevice(String deviceId, String label) async {}

  @override
  Future<void> switchDevice(String deviceId) async {}

  @override
  Future<void> forgetDevice(String deviceId) async {
    await _vault?.deleteNamespace('$_namespacePrefix/$deviceId');
    _baseUrl = null;
    _deviceId = null;
    _setStatus(const AdapterStatus(auth: AuthState.unauthenticated, link: LinkState.disconnected));
  }

  @override
  Future<void> logout({bool wipeCredentials = true}) async {
    if (wipeCredentials && _deviceId != null) {
      await forgetDevice(_deviceId!);
    } else {
      await disconnect();
    }
    _userDisconnected = false;
  }

  List<String> debugLog() => List.unmodifiable(_logLines);

  /// 当前 DSH base URL（未登录为 null）。守听服务据此派生 VCP 桥地址。
  String? get debugBaseUrl => _baseUrl;

  /// DSH 全文检索（统一搜索 sheet 用，复测 #17 项 5）：引擎 `session/search`
  /// ≤20 条命中。命中行以标题缓存补标题；snippet 进 subtitle。未连接返回空。
  Future<List<AgentSessionSummary>> searchFullText(String query) async {
    final client = _client;
    if (client == null || !client.hasAuth || query.trim().isEmpty) {
      return const [];
    }
    final r = await client.searchSessions(query);
    final items = r['items'];
    return [
      if (items is List)
        for (final it in items)
          if (it is Map && it['sessionId'] != null)
            AgentSessionSummary(
              platform: platform,
              sessionId: it['sessionId'].toString(),
              title: _sessionTitles[it['sessionId'].toString()] ?? '（全文命中）',
              subtitle: it['snippet']?.toString(),
              status: SessionStatus.unknown,
              lastActiveAt: DateTime.now(),
            ),
    ];
  }

  /// 语音听写后备是否可用（DSH 已连接）——SkVoice 无引擎设备的第二级引擎链。
  bool get speechDictateAvailable => _client?.hasAuth ?? false;

  /// PC 引擎听写（speech/catalog→prepare→transcribe 编排见 dsh_client）。
  /// 抛错带可读中文（引擎语义化错误直接透传给 SkVoice 提示）。
  Future<String> speechDictate(Uint8List wav) async {
    final client = _client;
    if (client == null || !client.hasAuth) {
      throw DshRpcException('DSH 未连接——PC 引擎识别不可用',
          code: 'speech_offline');
    }
    return client.speechDictate(wav);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _reconnectTimer?.cancel();
    for (final s in _followSubs.values) {
      await s.cancel();
    }
    _followSubs.clear();
    await _client?.dispose();
    _statusN.dispose();
    await _eventsController.close();
    super.dispose();
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
