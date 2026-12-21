import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

/// Antigravity 适配器 —— docs/phase0/05 结论：纯 WebView 承载 Google OAuth 不可行
/// （disallowed_useragent），主路径 = Custom Tabs 外部登录 + 远控 URL 直开。
///
/// 凭据模型（05 §3）：Google 会话天然持久于 Chrome Cookie（App 侧不可导出）；
/// App 侧持久化 instance URL + （若回调/人工注入存在）session token，加密存储。
/// 「OAuth token 持久化」的边界事实：Antigravity 不向第三方 App 签发独立 OAuth
/// token，Google 也禁止嵌入式 WebView OAuth —— 任何 token 类凭据只能来自
/// completeExternalLogin 回调注入或用户粘贴，有则加密持久化并用于探针。
///
/// 事件保真度（05 §4）：无原生 token 流（信令协议需登录后现场抓包——
/// 本网络 antigravity.google.com 不可达已实测记录，docs/phase0/09 §3），
/// 会话状态以探针状态机（[AgPageState]）低粒度映射统一事件流。
class AntigravityAdapter extends ChangeNotifier implements AgentAdapter {
  AntigravityAdapter();

  final _statusN = ValueNotifier<AdapterStatus>(const AdapterStatus());
  final _eventsController = StreamController<AgentEvent>.broadcast();

  CredentialVault? _vault;
  AdapterLog? _log;

  String? _instanceId;
  String? _instanceUrl;
  String? _sessionToken;
  AgPageState _pageState = AgPageState.unpaired;
  static const _namespacePrefix = 'ag';

  /// 远控会话的统一事件流伪 sessionId（AG 无多会话原生流）。
  static const remoteSessionId = 'ag-remote';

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

  /// 已配对实例 URL（设置/操作台展示与复制用；未配对 = null）。
  String? get instanceUrl => _instanceUrl;
  AgPageState get pageState => _pageState;
  bool get hasSessionToken => _sessionToken != null && _sessionToken!.isNotEmpty;

  /// Custom Tabs 启动器注入点（AppController 装配：原生通道唤起 + 结果回传）。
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
      _sessionToken = await vault.readSecret(ns, 'sessionToken');
      _pageState =
          _instanceId != null ? AgPageState.needsAuth : AgPageState.unpaired;
    }
    _logLine('adapter init (instance=${_instanceId != null}, token=${_sessionToken != null})');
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
    // instance URL + 元数据入密文册；token 无则暂缺（回调注入或探针后提示）
    await vault.writeSecret('$_namespacePrefix/$_instanceId', 'instanceId', _instanceId!);
    await vault.writeSecret('$_namespacePrefix/$_instanceId', 'instanceUrl', _instanceUrl!);

    // 登录在 Custom Tabs 完成（人工步骤）；打开后 Chrome 已登录则直接进工作台
    _setStatus(AdapterStatus(
      auth: AuthState.authenticating,
      link: LinkState.connecting,
      detail: '已配对 instance，正在打开 Custom Tabs 完成 Google 登录…',
    ));
    final launcher = customTabsLauncher;
    if (launcher != null) {
      final r = await launcher(Uri.parse(_instanceUrl!));
      if (r.ok) {
        _pageState = AgPageState.needsAuth;
        _setStatus(AdapterStatus(
          auth: AuthState.authenticating,
          link: LinkState.connected,
          lastConnectedAt: DateTime.now(),
          detail: '工作台已打开——若出现登录页请完成登录，回来后点「验证登录态」',
        ));
        _emitPageState();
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
    _pageState = AgPageState.needsAuth;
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
    final vault = _vault;
    final error = callbackParams['error'];
    if (error != null) {
      _setStatus(AdapterStatus(
          auth: AuthState.failed, link: LinkState.disconnected, detail: '登录中断：$error'));
      return AuthResult(false, error: '外部登录失败：$error');
    }
    final id = callbackParams['instanceId'] ?? _instanceId;
    if (id == null) return const AuthResult(false, error: '回调缺 instanceId');
    // 回调可携带的 token 类凭据 → 加密持久化（有则后续探针可带 Bearer）
    final token = callbackParams['token'] ?? callbackParams['jwt'];
    if (token != null && token.isNotEmpty && vault != null) {
      await vault.writeSecret('$_namespacePrefix/$id', 'sessionToken', token);
      _sessionToken = token;
    }
    _pageState = AgPageState.ready;
    _setStatus(AdapterStatus(
      auth: AuthState.authenticated,
      link: LinkState.connected,
      lastConnectedAt: DateTime.now(),
      detail: 'Google 登录完成（Chrome 持久会话）',
    ));
    _emitPageState();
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
    // 05 §3：Chrome Cookie 天然持久 → 用户侧零操作恢复；App 侧不发起启动网络探测
    // （避免不可达网络下阻塞启动），登录态由「验证登录态」显式探针判定。
    _pageState = AgPageState.needsAuth;
    _setStatus(AdapterStatus(
      auth: hasSessionToken ? AuthState.authenticated : AuthState.authenticating,
      link: LinkState.disconnected,
      detail: hasSessionToken
          ? 'instance 已配对（token 已加密恢复），可打开工作台或验证'
          : 'Antigravity instance 已配对，打开时验证登录态',
    ));
    _logLine('restore: instance=$_instanceId token=${hasSessionToken}');
  }

  // ---- 登录态探针（约束：网络探针必须带超时） ----

  /// GET instance URL，按响应分类页面状态：
  /// 200 → ready；3xx 跳 accounts.google.com/登录 → needsAuth（重新授权）；
  /// 连接失败 → unreachable（网络问题，区别于过期）。
  /// [url] 仅供测试注入（默认 instance URL）。
  Future<AgProbeOutcome> probeInstance(
      {Uri? url, Duration timeout = const Duration(seconds: 8)}) async {
    final stored = _instanceUrl == null ? null : Uri.tryParse(_instanceUrl!);
    final Uri? target = url ?? stored;
    if (target == null) {
      return const AgProbeOutcome(AgPageState.unpaired, '未配对 instance');
    }
    _logLine('probe → $url');
    final client = HttpClient();
    client.connectionTimeout = timeout;
    try {
      final req = await client.getUrl(target).timeout(timeout);
      if (hasSessionToken) {
        req.headers.set('authorization', 'Bearer $_sessionToken');
      }
      final res = await req.close().timeout(timeout);
      final location = res.headers.value('location') ?? '';
      final (state, detail) = classifyAgResponse(res.statusCode, location);
      _applyProbe(state, detail);
      return AgProbeOutcome(state, detail);
    } on TimeoutException {
      const d = '探针超时——网络不可达或代理未开';
      _applyProbe(AgPageState.unreachable, d);
      return const AgProbeOutcome(AgPageState.unreachable, d);
    } on SocketException catch (e) {
      final d = '网络不可达（${e.message}）——本网络可能无法访问 antigravity.google.com';
      _applyProbe(AgPageState.unreachable, d);
      return AgProbeOutcome(AgPageState.unreachable, d);
    } on HttpException catch (e) {
      final d = 'HTTP 错误：${e.message}';
      _applyProbe(AgPageState.unreachable, d);
      return AgProbeOutcome(AgPageState.unreachable, d);
    } finally {
      client.close(force: true);
    }
  }

  /// 测试注入：直接应用分类结果（socket 全链路在 flutter_test 内被 Mock）。
  @visibleForTesting
  void applyProbeForTest((AgPageState, String) classification, [String? url]) {
    if (url != null) _instanceUrl ??= url;
    _applyProbe(classification.$1, classification.$2);
  }

  void _applyProbe(AgPageState state, String detail) {
    _pageState = state;
    _logLine('probe → $state ($detail)');
    switch (state) {
      case AgPageState.ready:
        _setStatus(AdapterStatus(
          auth: AuthState.authenticated,
          link: LinkState.connected,
          lastConnectedAt: DateTime.now(),
          detail: detail,
        ));
      case AgPageState.needsAuth:
        _setStatus(AdapterStatus(
          auth: AuthState.expired,
          link: LinkState.disconnected,
          detail: detail,
        ));
      case AgPageState.unreachable:
        _setStatus(_statusN.value.copyWith(
          link: LinkState.disconnected,
          clearDetail: true,
          detail: detail,
        ));
      case AgPageState.unpaired:
        break;
    }
    _emitPageState();
  }

  /// 页面状态 → 统一事件流（低粒度：AG 无原生事件流，状态变化整段下发）。
  void _emitPageState() {
    final status = switch (_pageState) {
      AgPageState.ready => SessionStatus.running,
      AgPageState.needsAuth => SessionStatus.waitingApproval,
      AgPageState.unreachable => SessionStatus.error,
      AgPageState.unpaired => SessionStatus.unknown,
    };
    _eventsController.add(SessionStateEvent(remoteSessionId,
        status: status,
        title: 'Antigravity 远控',
        lastActiveAt: DateTime.now()));
  }

  /// 打开远控工作台（Custom Tabs；Chrome 已登录则直达）。
  Future<AuthResult> openWorkbench() async {
    final launcher = customTabsLauncher;
    final url = _instanceUrl;
    if (launcher == null || url == null) {
      return const AuthResult(false, error: '未配对 instance 或未接 Custom Tabs');
    }
    final r = await launcher(Uri.parse(url));
    if (r.ok) {
      _setStatus(_statusN.value.copyWith(
        link: LinkState.connected,
        clearDetail: true,
        detail: '工作台已打开——登录态以页面为准，回来后可点「验证登录态」',
        lastConnectedAt: DateTime.now(),
      ));
    }
    return r;
  }

  // ---- 会话（信令协议阻塞：登录后现场抓包评估，05 §2 方案 B） ----

  @override
  Future<List<AgentSessionSummary>> listSessions() async => const [];

  @override
  Future<void> openSession(String sessionId) async {
    _logLine('openSession → 信令协议阻塞（WebRTC datachannel 需登录后抓包，docs/phase0/09 §3）');
  }

  @override
  Future<void> closeSession(String sessionId) async {}

  @override
  Future<List<AgentTurn>> history(String sessionId, {int limit = 100}) async =>
      const [];

  @override
  Future<void> sendMessage(String sessionId, String text,
          {List<PendingAttachment>? attachments}) async =>
      throw UnimplementedError('AG 原生发送需 WebRTC datachannel（信令抓包阻塞）');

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
            credentialInvalid: _pageState == AgPageState.needsAuth,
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
      _sessionToken = null;
      _pageState = AgPageState.unpaired;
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

/// 响应分类（纯函数，flutter_test 对 HttpClient 有全局 Mock，socket 全链路
/// 无法在 widget test 内跑——分类逻辑独立出来直测）。
(AgPageState, String) classifyAgResponse(int status, String location) {
  if (status >= 300 && status < 400) {
    final l = location.toLowerCase();
    if (l.contains('accounts.google.com') ||
        l.contains('sign') ||
        l.contains('login')) {
      return (AgPageState.needsAuth, '登录态已过期——点「打开工作台」重新授权');
    }
    return (AgPageState.ready, 'instance 可达（重定向 $status）');
  }
  if (status >= 200 && status < 300) {
    return (AgPageState.ready, '远控工作台可达');
  }
  if (status == 401 || status == 403) {
    return (AgPageState.needsAuth, '需要重新授权（HTTP $status）');
  }
  return (AgPageState.needsAuth, 'instance 响应异常（HTTP $status）');
}

/// AG 页面状态机（探针驱动；信令抓包后可细化）。
enum AgPageState {
  /// 未配对 instance。
  unpaired,

  /// 网络不可达（区别于登录过期——常见于本网络无法访问 Google 域）。
  unreachable,

  /// 需要登录/重新授权（Google 会话过期或未登录）。
  needsAuth,

  /// 工作台可达（Chrome 已登录）。
  ready,
}

class AgProbeOutcome {
  const AgProbeOutcome(this.state, this.detail);
  final AgPageState state;
  final String detail;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
