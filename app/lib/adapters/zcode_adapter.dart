import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:zcode_client/zcode_client.dart';

import 'zcode_v4_state.dart';

/// ZCode 适配器 —— V2 云 relay + 桥控制流 + Conversation V4 全链路。
///
/// 帧流（docs/phase0/08 §16-§20 + 复测 #10 通道面修正）：
/// ① relay data{zcode_type: bootstrap-request/-response、workspace-list-request/-response、
///    workspace-bridge-open/-ready/-error}（控制通道，明文 JSON）
/// ② relay data{zcode_type: rpc-frame/-ack}（bridge 会话字节管道；
///    逻辑字节 = **通道 RPC 二进制值流**：helloConversationV4 →
///    initializeConversationV4（裸 clientHello）→ subscribeSessionsIndexV4 →
///    subscribeConversationV4 → sendConversationCommandV4）
/// ③ 事件 onDynamicSessionsIndexFrame / onDynamicConversationFrame →
///    wire 帧（complete/fragment）→ topic 帧 → 行状态 → 统一事件流。
///
/// 复测 #10：「远控已接但看不到会话」根因 = 桥内逻辑面发的是裸 JSON-RPC，
/// 桌面桥期望通道 RPC（`v4/*` 方法表是桌面网关→运行时的内部面）。
/// 已对齐三个独立参照：官方 Web 远控页提取、鸿蒙原生栈、社区 zcode_remote。
///
/// JWT：z.ai OAuth（docs/phase0/09）取得后注入并加密持久化；
/// terminal token（60s 一次性）每次连接现取现用。
class ZcodeAdapter extends ChangeNotifier implements AgentAdapter {
  ZcodeAdapter();

  final _statusN = ValueNotifier<AdapterStatus>(const AdapterStatus());
  final _eventsController = StreamController<AgentEvent>.broadcast();
  final _logLines = <String>[];
  final _math = Random.secure();

  CredentialVault? _vault;
  AdapterLog? _log;
  ZcodeRelayV2Client? _relay;
  StreamSubscription<RelayFrame>? _frameSub;
  StreamSubscription<RelayState>? _stateSub;
  bool _disposed = false;

  /// 多设备：deviceId → 密文 namespace `zcode/<deviceId>`。
  final Map<String, ZcodeDeviceMeta> _devices = {};
  String? _activeDeviceId;

  /// V2 会话索引缓存（sessionId → 摘要）。
  final Map<String, ZcodeSessionRow> _sessionRows = {};

  // ---- 桥 / V4 会话 ----
  String? _bridgeSessionId;
  String? _activeWorkspaceKey;
  Map<String, dynamic>? _activeWorkspace;
  RpcFrameEncoder? _frameEncoder;
  RpcFrameAssembler? _frameAssembler;

  /// 复测 #10：桥内逻辑面 = **通道 RPC**（ChannelClient，二进制值流）。
  /// 旧实现发裸 JSON-RPC —— 桌面桥按值编码解析，JSON 文本被静默丢弃，
  /// hello 起全部 15s 超时 → 会话索引永远为空（远控已接但没有会话）。
  ChannelClient? _channel;
  final Map<String, ZcodeV4SessionState> _v4Sessions = {};
  String? _sessionsIndexSubscription;
  Map<String, dynamic> _sessionsIndexScope = const {};
  final List<Map<String, dynamic>> _stagedIndexFrames = [];
  int _indexSeq = 0;
  String? _indexLogEpoch;
  void Function()? _indexListenCancel;
  final Map<String, void Function()> _convListenCancels = {};
  Timer? _v4Watchdog;
  String? _clientId;

  /// 状态迟滞（真机复测修复「已连接/连接中」横跳）：relay 短暂抖动不回退。
  Timer? _downgradeTimer;
  static const _hysteresis = Duration(milliseconds: 2500);

  /// OAuth 注入的 z.ai JWT（loginJwt 后加密持久化）。
  String? _jwt;

  @override
  AgentPlatform get platform => AgentPlatform.zcode;

  @override
  ValueListenable<AdapterStatus> get status => _statusN;

  @override
  Stream<AgentEvent> get events => _eventsController.stream;

  bool get hasDevice => _activeDeviceId != null;

  /// 当前活跃设备 id（ZCode 平台 UI 高亮用）。
  String? get activeDeviceId => _activeDeviceId;

  /// 会话的 Conversation V4 状态机（ZCode 平台 UI 直接渲染行模型）；
  /// 未订阅过的会话 = null。
  ZcodeV4SessionState? v4StateOf(String sessionId) => _v4Sessions[sessionId];

  /// 活跃 V4 会话（最近一帧到达的）—— 供 UI 默认打开。
  Iterable<ZcodeV4SessionState> get v4Sessions => _v4Sessions.values;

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
    await _loadJwt();
    _logLine('adapter init (${_devices.length} devices, jwt=${_jwt != null})');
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
    if (_activeDeviceId == null && _devices.isNotEmpty) {
      _activeDeviceId = _devices.keys.first;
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

  String _canonicalSecret(PairUrl pair) => pair.isV2
      ? 'v2|${pair.sid}|${pair.mid ?? ''}'
      : 'v1|${pair.host}:${pair.port}|${pair.sid}|${pair.hash}';

  String _deviceIdOf(PairUrl pair) {
    final basis =
        pair.isV2 ? 'v2-${pair.sid}' : 'v1-${pair.host}:${pair.port}-${pair.sid}';
    return basis.hashCode.toUnsigned(32).toRadixString(36).padLeft(7, '0');
  }

  // ---- JWT 持久化（OAuth 人工步骤产物；docs/phase0/09） ----

  Future<void> _loadJwt() async {
    final ns = _activeDeviceId == null ? null : 'zcode/$_activeDeviceId';
    if (ns == null) return;
    _jwt = await _vault?.readSecret(ns, 'jwt');
  }

  /// 注入并加密持久化 z.ai JWT（WebView 回调 / 粘贴路径）。
  Future<void> loginJwt(String jwt) async {
    _jwt = jwt.trim();
    final id = _activeDeviceId;
    if (id != null) {
      await _vault?.writeSecret('zcode/$id', 'jwt', _jwt!);
    }
    _logLine('jwt injected（加密持久化）');
  }

  /// 一步式：注入 JWT → 加密持久化 → 重连当前设备。
  Future<AuthResult> connectWithJwt(String jwt) async {
    await loginJwt(jwt);
    return connectWithStoredJwt();
  }

  bool get hasJwt => _jwt != null && _jwt!.isNotEmpty;

  /// 用已注入 JWT 立即重连当前设备（OAuth 完成后的回调路径）。
  Future<AuthResult> connectWithStoredJwt() async {
    if (!hasJwt) {
      return const AuthResult(false, error: '尚未注入 z.ai JWT');
    }
    final sid = await _vault?.readSecret('zcode/${_activeDeviceId ?? ''}', 'sid');
    if (sid == null) return const AuthResult(false, error: '无已配对设备凭据');
    return _connectRelay(sid);
  }

  // ---- 设置固定持久化（复测需求：URL 与 JWT 像 DSH 一样在设置里固定）----
  //
  // 独立于「配对设备」的配置命名空间 zcode/config：jwt + pairUrl。
  // 一次配置 → 加密落库 → 重启自动恢复连接（restoreOnBoot 优先走它）。

  static const _configNs = 'zcode/config';

  /// 保存设置卡里的固定 JWT（并立即生效 + 迁移进活跃设备命名空间）。
  Future<void> saveStoredJwt(String jwt) async {
    final t = jwt.trim();
    if (t.isEmpty) return;
    await _vault?.writeSecret(_configNs, 'jwt', t);
    _jwt = t;
    final id = _activeDeviceId;
    if (id != null) await _vault?.writeSecret('zcode/$id', 'jwt', t);
    _logLine('config jwt saved');
    notifyListeners();
  }

  /// 保存设置卡里的固定配对 URL（V1/V2 皆可）。
  Future<void> saveStoredPairUrl(String url) async {
    final t = url.trim();
    if (t.isEmpty) return;
    await _vault?.writeSecret(_configNs, 'pairUrl', t);
    _logLine('config pairUrl saved');
    notifyListeners();
  }

  /// 设置卡回显用（无则空串）。
  Future<String> storedJwt() async =>
      await _vault?.readSecret(_configNs, 'jwt') ?? _jwt ?? '';

  Future<String> storedPairUrl() async =>
      await _vault?.readSecret(_configNs, 'pairUrl') ?? '';

  /// 清除固定配置（JWT + URL；不动已配对设备凭据）。
  Future<void> clearStoredConfig() async {
    await _vault?.deleteSecret(_configNs, 'jwt');
    await _vault?.deleteSecret(_configNs, 'pairUrl');
    notifyListeners();
  }

  /// 用设置固定配置连接：配对 URL 优先（解析→连接），退回仅 JWT 路径。
  Future<AuthResult> connectFromStoredConfig() async {
    final jwt = await storedJwt();
    if (jwt.isNotEmpty && jwt != _jwt) _jwt = jwt;
    final url = await storedPairUrl();
    if (url.isNotEmpty) {
      final u = Uri.tryParse(url);
      if (u != null) return loginFromUrl(u);
    }
    return connectWithStoredJwt();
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
    await _persistDevice(pair, setActive: true);
    final sid = pair.sid;
    final r = await _connectRelay(sid);
    if (r.ok) {
      _devicesRefresh();
    }
    return r;
  }

  Future<void> _devicesRefresh() async {
    await _loadDeviceMeta();
    notifyListeners();
  }

  /// relay 连接 + 握手 + V4 引导（bootstrap → workspace → bridge → hello）。
  Future<AuthResult> _connectRelay(String sid) async {
    try {
      final relay = _relayOf();
      _wireRelay(relay);
      final ack = await relay.connect(sid, deviceName: 'shorekeeper');
      if (ack != null && ack.type == 'error') {
        final code = ack.errorCode ?? 'UNKNOWN';
        _setStatus(AdapterStatus(
          auth: code == 'AUTH_FAILED' ? AuthState.failed : AuthState.authenticating,
          link: LinkState.disconnected,
          detail: 'relay 拒绝：$code',
        ));
        return AuthResult(false, error: 'relay 错误 $code（${ack.raw['message'] ?? ''}）');
      }
      // auth_ack 到手 → 发起桥引导（异步，状态由 _onRelayFrame 推进）
      _sendControl({
        'zcode_type': 'bootstrap-request',
        'requestId': _rid(),
        'terminalClientSessionId': _terminalSessionId(),
        if (hasJwt) 'jwt': _jwt,
      });
      _setStatus(AdapterStatus(
        auth: AuthState.authenticated,
        link: LinkState.connected,
        lastConnectedAt: DateTime.now(),
        detail: 'relay 已配对，正在引导工作区…',
      ));
      return AuthResult(true,
          device: PairedDevice(
            id: _activeDeviceId ?? 'zcode',
            platform: platform,
            label: _devices[_activeDeviceId]?.label ?? 'ZCode',
            addedAt: DateTime.now(),
            lastConnectedAt: DateTime.now(),
          ));
    } on RelayAuthRequired catch (e) {
      _setStatus(AdapterStatus(
          auth: AuthState.expired,
          link: LinkState.disconnected,
          detail: '$e（注入 z.ai JWT 后可连接：登录 z.ai → 粘贴 JWT）'));
      return AuthResult(false, error: '$e');
    } catch (e) {
      _logLine('login failed: $e');
      _setStatus(AdapterStatus(
          auth: AuthState.failed, link: LinkState.disconnected, detail: '$e'));
      return AuthResult(false, error: e.toString());
    }
  }

  @override
  Future<AuthResult> completeExternalLogin(Map<String, String> callbackParams) async {
    final jwt = callbackParams['jwt'] ?? callbackParams['token'];
    if (jwt == null || jwt.isEmpty) {
      return const AuthResult(false, error: '回调缺 jwt/token 参数');
    }
    await loginJwt(jwt);
    return connectWithStoredJwt();
  }

  @override
  Future<void> restoreOnBoot() async {
    final vault = _vault;
    if (vault == null) return;
    // ① 设置固定配置优先（复测需求：URL/JWT 固定持久化后重启直连）
    final cfgJwt = await vault.readSecret(_configNs, 'jwt');
    if (cfgJwt != null && cfgJwt.isNotEmpty) _jwt = cfgJwt;
    final cfgUrl = await vault.readSecret(_configNs, 'pairUrl');
    if (cfgUrl != null && cfgUrl.isNotEmpty) {
      final u = Uri.tryParse(cfgUrl);
      if (u != null) {
        _setStatus(const AdapterStatus(
            auth: AuthState.authenticating,
            link: LinkState.connecting,
            detail: '正在用固定配置恢复 ZCode…'));
        final r = await loginFromUrl(u);
        if (r.ok) return;
        _logLine('config restore failed: ${r.error}，回退设备凭据');
      }
    }
    // ② 配对设备凭据
    if (_activeDeviceId == null) return;
    final ns = 'zcode/$_activeDeviceId';
    final sid = await vault.readSecret(ns, 'sid');
    if (sid == null) return;
    await _loadJwt();
    _setStatus(const AdapterStatus(
        auth: AuthState.authenticating,
        link: LinkState.connecting,
        detail: '正在静默恢复 ZCode 配对…'));
    final r = await _connectRelay(sid);
    if (!r.ok) {
      // 保持 expired 状态与提示（不抛）
      _logLine('restore: ${r.error}');
    }
  }

  ZcodeRelayV2Client _relayOf() {
    final relay = _relay;
    if (relay != null) return relay;
    return _relay = ZcodeRelayV2Client(
      apiOrigin: ZcodeRelayV2.defaultApiOrigin,
      tokenProvider: _JwtInjectionProvider(this),
    );
  }

  String _terminalSessionId() =>
      'sk-${_deviceIdSeed()}-${DateTime.now().millisecondsSinceEpoch ~/ 1000}';

  String _deviceIdSeed() => (_activeDeviceId ?? 'dev').substring(0, min(8, (_activeDeviceId ?? 'dev').length));

  String _rid() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36) + _math.nextInt(999).toString();

  String _ensureClientId() =>
      _clientId ??= 'sk-${_math.nextInt(0x7FFFFFFF).toRadixString(36)}';

  String _newBridgeSessionId() {
    final b = base64Url.encode(List.generate(12, (_) => _math.nextInt(256)));
    return 'bridge-${b.replaceAll(RegExp('[^A-Za-z0-9._~-]'), '').substring(0, 14)}';
  }

  String _newCommandId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_math.nextInt(0xFFFFF).toRadixString(36)}';

  // ---- relay 帧路由 ----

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
      // 迟滞：连接态 → 抖动态（waitingPair/connecting/reconnecting）延迟生效，
      // KICKED/需要登录/断开（明确状态变化）立即生效。
      switch (s) {
        case RelayState.paired:
          _downgradeTimer?.cancel();
          _downgradeTimer = null;
          _setStatus(cur.copyWith(
              auth: AuthState.authenticated,
              link: LinkState.connected,
              detail: '已连接 relay'));
        case RelayState.waitingPair:
        case RelayState.reconnecting:
        case RelayState.connecting:
          if (cur.link != LinkState.connected) {
            _setStatus(cur.copyWith(
                link: LinkState.connecting,
                detail: s == RelayState.waitingPair ? '等待桌面端确认配对…' : null,
                clearDetail: s != RelayState.waitingPair));
            return;
          }
          _downgradeTimer?.cancel();
          _downgradeTimer = Timer(_hysteresis, () {
            _downgradeTimer = null;
            if (_disposed) return;
            _setStatus(_statusN.value.copyWith(
                link: LinkState.connecting,
                detail: '链路抖动，保持连接…',
                clearDetail: true));
          });
        case RelayState.kicked:
          _downgradeTimer?.cancel();
          _downgradeTimer = null;
          _setStatus(cur.copyWith(
              auth: AuthState.expired,
              link: LinkState.disconnected,
              clearDetail: true,
              detail: '会话被顶替（KICKED）——请重新扫码'));
        case RelayState.authRequired:
          _downgradeTimer?.cancel();
          _downgradeTimer = null;
          _setStatus(cur.copyWith(
              auth: AuthState.expired,
              link: LinkState.disconnected,
              clearDetail: true,
              detail: '需要 z.ai 登录（注入 JWT）'));
        case RelayState.disconnected:
          _downgradeTimer?.cancel();
          _downgradeTimer = null;
          _setStatus(cur.copyWith(link: LinkState.disconnected));
      }
    });
  }

  /// 入站 relay 帧 → 控制通道 / rpc-frame / 会话索引 / 推送。
  void _onRelayFrame(RelayFrame f) {
    switch (f.type) {
      case 'pair_status_ack':
      case 'auth_ack':
        break;
      case 'data':
        final payload = f.payload;
        if (payload == null) return;
        final zt = payload['zcode_type']?.toString() ?? '';
        switch (zt) {
          case 'rpc-frame':
            _ingestRpcFrame(payload);
          case 'rpc-frame-ack':
            _logLine('rpc-frame-ack ${payload['ackMessageSeq']}');
          case 'bootstrap-response':
            _logLine('bootstrap ok（workspaces 响应）');
            _sendControl({
              'zcode_type': 'workspace-list-request',
              'requestId': _rid(),
            });
          case 'workspace-list-response':
          case 'workspace-list-updated':
            _onWorkspaceList(payload);
          case 'workspace-bridge-ready':
            _onBridgeReady(payload);
          case 'workspace-bridge-error':
            _logLine('bridge error: ${payload['error']}（${payload['reason']}）');
            _setStatus(_statusN.value.copyWith(
                clearDetail: true, detail: '桥接失败：${payload['error']}'));
          case 'workspace-reconnect-response':
            _logLine('reconnect response: ${payload['success']}');
          case 'bridge-degraded':
            _logLine('bridge-degraded ${payload['reason']}');
            _resetBridge();
          case 'notification':
            _onNotificationPush(payload);
          case 'mobile-task-view-update':
            _logLine('task-view update');
          default:
            _logLine('data zcode_type=$zt');
        }
      case 'error':
        break; // 已由 state 投影处理
      default:
        _logLine('frame ${f.type}');
    }
  }

  void _sendControl(Map<String, dynamic> payload) {
    _relay?.sendData(payload);
    _logLine('→ ${payload['zcode_type']}');
  }

  void _onWorkspaceList(Map<String, dynamic> payload) {
    final result = payload['result'];
    if (result is! Map<String, dynamic>) return;
    final workspaces = result['workspaces'];
    if (workspaces is! List || workspaces.isEmpty) {
      _logLine('workspace list 空');
      return;
    }
    final first = workspaces.first;
    if (first is! Map<String, dynamic>) return;
    _activeWorkspace = first;
    _activeWorkspaceKey = first['workspaceKey']?.toString() ??
        first['workspacePath']?.toString();
    _logLine('workspace → ${first['label'] ?? _activeWorkspaceKey}');
    // 开桥（bridgeSessionId 终端自铸，regex ^[A-Za-z0-9._~-]+$）
    _bridgeSessionId = _newBridgeSessionId();
    _sendControl({
      'zcode_type': 'workspace-bridge-open',
      'requestId': _rid(),
      'bridgeSessionId': _bridgeSessionId,
      'workspaceKey': _activeWorkspaceKey,
    });
  }

  void _onBridgeReady(Map<String, dynamic> payload) {
    _logLine('bridge ready（${payload['bridgeSessionId']}）');
    _frameEncoder = RpcFrameEncoder(bridgeSessionId: _bridgeSessionId);
    _frameAssembler = RpcFrameAssembler()
      ..onComplete = (bytes, seq) => _channel?.handleMessage(bytes);
    // 复测 #10：通道 RPC 客户端（先等桌面 [200] Initialize，再发调用）
    _channel?.dispose();
    _channel = ChannelClient(sendBody: _sendLogicalBytes, onLog: _logLine);
    _startV4();
  }

  void _resetBridge() {
    _bridgeSessionId = null;
    _frameEncoder = null;
    _frameAssembler = null;
    _channel?.dispose();
    _channel = null;
    _indexListenCancel?.call();
    _indexListenCancel = null;
    _convListenCancels.clear();
    // 桥恢复后服务端订阅态已死 —— 全部会话重订阅（社区实现同款）
    for (final s in _v4Sessions.values) {
      s.subscriptionId = null;
    }
  }

  // ---- V4 生命周期 ----

  /// rpc-frame → 逻辑字节（JSON-RPC）。
  void _ingestRpcFrame(Map<String, dynamic> payload) {
    final asm = _frameAssembler;
    if (asm == null) return;
    final ack = asm.ingest(payload);
    if (ack != null) {
      _sendControl({
        'zcode_type': 'rpc-frame-ack',
        'bridgeSessionId': _bridgeSessionId,
        'ackMessageSeq': ack,
      });
    }
  }

  /// 出站通道体 → rpc-frame 分片 → relay data。
  int _messageSeq = 0;

  void _sendLogicalBytes(Uint8List bytes) {
    final enc = _frameEncoder;
    if (enc == null) {
      _logLine('sendLogical：桥未就绪');
      return;
    }
    final frames = enc.encode(OutgoingRpcMessage(bytes, ++_messageSeq));
    for (final fr in frames) {
      _relay?.sendData(fr);
    }
    _logLine('→ rpc-frame ${bytes.length}B（${frames.length} 片）');
  }

  /// V4 启动序列（复测 #10：通道面）。
  ///
  /// 顺序纪律（社区实现 lessons）：
  /// ① hello → ② initialize（**裸 clientHello**，appVersion=桌面协议版本
  /// 3.6.5 —— 传应用版本/unknown 会在能力协商中禁用 sessions-index）；
  /// ③ **先挂帧监听**再 subscribe；④ subscribe 带 `runtimePolicy:
  /// 'existing-only'`，超时放宽 60s（桌面可能要先预热运行时）；
  /// ⑤ ack 前到达的帧暂存，ack 后回放。
  Future<void> _startV4() async {
    final ch = _channel;
    if (ch == null) return;
    try {
      // ① hello
      final hello = await ch
          .call(ZChannel.zcodeAgent, V4Const.cHello, [], timeout: const Duration(seconds: 20));
      _logLine('hello: ${hello is Map ? (hello['clientMode'] ?? hello['connectionId']) : hello}');
      // ② initialize
      await ch.call(ZChannel.zcodeAgent, V4Const.cInitialize,
          [buildClientHello(clientId: _ensureClientId())],
          timeout: const Duration(seconds: 20));
      _logLine('v4 initialized');
      // ③④ sessions-index：先监听后订阅
      _sessionsIndexScope = v4Scope(_activeWorkspace ?? const {});
      _indexListenCancel?.call();
      _stagedIndexFrames.clear();
      _indexListenCancel = ch.addEventListener(
          ZChannel.zcodeAgent, V4Const.eSessionsIndexFrame,
          _onSessionsIndexWireFrame,
          arg: _sessionsIndexScope);
      final ack = await ch.call(
          ZChannel.zcodeAgent,
          V4Const.cSubscribeSessionsIndex,
          [
            {..._sessionsIndexScope, 'runtimePolicy': 'existing-only'}
          ],
          timeout: const Duration(seconds: 60));
      final subId =
          ((ack as Map?)?['ack'] as Map?)?['subscriptionId']?.toString();
      _sessionsIndexSubscription = subId;
      _logLine('sessions-index ack: $subId');
      // ⑤ 回放 ack 前到达的帧
      final staged = List<Map<String, dynamic>>.from(_stagedIndexFrames);
      _stagedIndexFrames.clear();
      for (final f in staged) {
        _acceptSessionsIndexFrame(f);
      }
      _setStatus(_statusN.value.copyWith(
          clearDetail: true, detail: '已同步会话索引（${_sessionRows.length} 个会话）'));
      // 快照兜底：8s 内没有任何索引帧 → resync
      final rowsAtSubscribe = _sessionRows.length;
      Timer(const Duration(seconds: 8), () {
        if (_disposed || _sessionRows.isNotEmpty) return;
        if (_sessionRows.length == rowsAtSubscribe) {
          _logLine('索引快照 8s 未达 → resync');
          _resyncSessions();
        }
      });
      // 看门狗：20s 无帧 → resync
      _v4Watchdog?.cancel();
      _v4Watchdog = Timer.periodic(const Duration(seconds: 20), (_) {
        final anyLive = _v4Sessions.values.any((s) =>
            DateTime.now().difference(s.lastFrameAt).inSeconds < 20);
        if (!anyLive && _activeWorkspaceKey != null) {
          _logLine('watchdog: 静默超阈值 → resync');
          _resyncSessions();
        }
      });
    } catch (e) {
      _logLine('V4 启动失败：$e');
      _setStatus(_statusN.value.copyWith(
          clearDetail: true, detail: '会话同步失败，正在重试…'));
      _v4Retry?.cancel();
      _v4Retry = Timer(Duration(milliseconds: _v4BackoffMs), () {
        _v4BackoffMs = (_v4BackoffMs * 2).clamp(2000, 30000);
        if (!_disposed && _channel != null) _startV4();
      });
    }
  }

  Timer? _v4Retry;
  int _v4BackoffMs = 2000;

  /// 事件帧（onDynamicSessionsIndexFrame）→ wire（complete/fragment）→ 内层帧。
  void _onSessionsIndexWireFrame(Object? data) {
    if (data is! Map) return;
    final wire = Map<String, dynamic>.from(data);
    final topic = sessionsIndexTopic(_sessionsIndexScope);
    if (wire['topic'] != topic) return;
    if (wire['kind'] == 'complete') {
      final inner = wire['frame'];
      if (inner is Map<String, dynamic>) _acceptSessionsIndexFrame(inner);
      return;
    }
    if (wire['kind'] == 'fragment') {
      final inner = _wireAssembler.ingest(wire);
      if (inner != null) _acceptSessionsIndexFrame(inner);
    }
  }

  /// 内层帧：订阅号过滤 + 快照/增量应用（seq 连续性，跳变 → resync）。
  void _acceptSessionsIndexFrame(Map<String, dynamic> inner) {
    final sub = _sessionsIndexSubscription;
    if (sub == null || inner['subscriptionId'] != sub) {
      if (sub == null) _stagedIndexFrames.add(inner);
      return;
    }
    final frame = V4SessionsIndexFrame(inner);
    if (frame.isSnapshot) {
      _indexSeq = frame.seqRange?.toSeq ?? _indexSeq;
      _indexLogEpoch = inner['logEpoch']?.toString() ?? _indexLogEpoch;
      _onSessionsIndexFrame(frame);
      return;
    }
    final range = frame.seqRange;
    if (range != null && range.fromSeq != _indexSeq) {
      _logLine('索引 deltas 序列断裂（from=${range.fromSeq} 本地=$_indexSeq）→ resync');
      _resyncSessions();
      return;
    }
    _indexSeq = range?.toSeq ?? _indexSeq;
    _onSessionsIndexFrame(frame);
  }

  Map<String, dynamic> _v4WorkspaceOf() {
    final w = _activeWorkspace ?? const {};
    return v4Workspace(
      workspaceKey: w['workspaceKey']?.toString() ?? _activeWorkspaceKey ?? 'unknown',
      workspacePath: w['workspacePath']?.toString(),
      workspaceIdentity: w['workspaceIdentity']?.toString(),
    );
  }

  Future<void> _resyncSessions() async {
    final sub = _sessionsIndexSubscription;
    if (sub == null) return;
    try {
      await _channel?.call(
          ZChannel.zcodeAgent,
          V4Const.cResyncSessionsIndex,
          [
            {
              ..._sessionsIndexScope,
              'subscriptionId': sub,
              'runtimePolicy': 'existing-only',
              if (_indexLogEpoch != null)
                'base': {'logEpoch': _indexLogEpoch, 'seq': _indexSeq},
            }
          ],
          timeout: const Duration(seconds: 30));
    } catch (e) {
      _logLine('resync 失败：$e');
    }
  }

  /// wire 帧（complete/fragment）→ topic 帧 → 会话状态
  /// （复测 #10：会话帧同样经 onDynamicConversationFrame 事件到达）。
  final TopicWireAssembler _wireAssembler = TopicWireAssembler();

  void _onConversationWireFrame(Object? data) {
    if (data is! Map) return;
    final wire = Map<String, dynamic>.from(data);
    if (wire['kind'] == 'complete') {
      final inner = wire['frame'];
      if (inner is Map<String, dynamic>) _routeTopicFrame(inner);
      return;
    }
    if (wire['kind'] == 'fragment') {
      final inner = _wireAssembler.ingest(wire);
      if (inner != null) _routeTopicFrame(inner);
    }
  }

  void _routeTopicFrame(Map<String, dynamic> inner) {
    final tf = V4TopicFrame(inner);
    final topic = tf.topic;
    if (topic.startsWith('sessions-index/')) {
      _acceptSessionsIndexFrame(inner);
      return;
    }
    if (topic.startsWith('conversation/')) {
      final sessionId = topic.substring('conversation/'.length);
      final state = _v4Sessions[sessionId] ?? _makeSessionState(sessionId);
      state.applyTopicFrame(tf);
      _syncSessionRow(state);
    }
  }

  ZcodeV4SessionState _makeSessionState(String sessionId) {
    final s = ZcodeV4SessionState(sessionId, (e) {
      if (!_eventsController.isClosed) _eventsController.add(e);
    }, _logLine);
    _v4Sessions[sessionId] = s;
    return s;
  }

  /// 会话状态 → 会话索引行（列表页）。已有真标题时保留（占位符不回写覆盖）。
  void _syncSessionRow(ZcodeV4SessionState s) {
    final controlPhase = s.control?['phase']?.toString();
    final existing = _sessionRows[s.sessionId];
    final realTitle = existing != null && !existing.title.startsWith('(会话');
    _sessionRows[s.sessionId] = ZcodeSessionRow(
      sessionId: s.sessionId,
      title: realTitle
          ? existing.title
          : '(会话 ${s.sessionId.substring(0, min(8, s.sessionId.length))})',
      phase: controlPhase ?? 'unknown',
      lastActivityAt: DateTime.now(),
    );
    notifyListeners();
  }

  /// 会话索引帧 → 行缓存 + 统一事件。
  void _onSessionsIndexFrame(V4SessionsIndexFrame frame) {
    if (frame.isSnapshot) {
      for (final s in frame.sessions) {
        _upsertSessionRow(s);
      }
      if (frame.sessions.isNotEmpty) {
        _setStatus(_statusN.value.copyWith(
            clearDetail: true,
            detail: '已同步 ${_sessionRows.length} 个会话'));
      }
    } else {
      final d = frame.delta;
      if (d == null) return;
      if (d.$1 == 'session.upserted' && d.$2 != null) {
        _upsertSessionRow(d.$2!);
      } else if (d.$1 == 'session.removed' && d.$3 != null) {
        _sessionRows.remove(d.$3);
        notifyListeners();
      }
    }
  }

  void _upsertSessionRow(V4SessionEntry e) {
    _sessionRows[e.sessionId] = ZcodeSessionRow(
      sessionId: e.sessionId,
      title: e.title.isEmpty ? '(未命名会话)' : e.title,
      phase: e.phase,
      lastPreview: e.lastAssistantPreview,
      lastActivityAt: e.lastActivityAt ?? DateTime.now(),
    );
    _eventsController.add(SessionStateEvent(e.sessionId,
        status: _phaseStatus(e.phase),
        title: e.title,
        lastActiveAt: e.lastActivityAt ?? DateTime.now()));
    notifyListeners();
  }

  SessionStatus _phaseStatus(String? phase) => switch (phase) {
        'running' || 'prewarming' || 'busy' => SessionStatus.running,
        'waiting-approval' || 'waitingApproval' => SessionStatus.waitingApproval,
        'completed' || 'completedSuccess' => SessionStatus.completed,
        'completedInterrupted' || 'cancelled' => SessionStatus.cancelled,
        'error' => SessionStatus.error,
        _ => SessionStatus.unknown,
      };

  /// 推送帧（asar schema：kind: question|approval|plan|task_completed|task_failed）。
  void _onNotificationPush(Map<String, dynamic> payload) {
    final kind = payload['kind']?.toString() ?? '';
    final sid = payload['session_id']?.toString() ?? '';
    final interactionId =
        payload['interaction_id']?.toString() ?? payload['event_id']?.toString() ?? '';
    final state = payload['state']?.toString() ?? 'open';
    if (state != 'open') return;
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
            ApprovalOption(optionId: 'accept', label: '允许', kind: ApprovalKind.allowOnce),
            ApprovalOption(optionId: 'decline', label: '拒绝', kind: ApprovalKind.deny),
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
            running: r.phase == 'running' || r.phase == 'prewarming' || r.phase == 'busy',
          ),
      ];

  @override
  Future<void> openSession(String sessionId) async {
    if (_activeWorkspaceKey == null) {
      _logLine('openSession($sessionId)：workspace 未就绪');
      return;
    }
    final ch = _channel;
    if (ch == null) return;
    final state = _makeSessionState(sessionId);
    state.pendingSubscriptionTopic = 'conversation/$sessionId';
    // 复测 #10：会话帧监听（每会话一个，arg=scope；先监听后订阅）
    _convListenCancels.remove(sessionId)?.call();
    _convListenCancels[sessionId] = ch.addEventListener(
        ZChannel.zcodeAgent, V4Const.eConversationFrame,
        _onConversationWireFrame,
        arg: _sessionsIndexScope);
    try {
      final ack = await ch.call(
          ZChannel.zcodeAgent,
          V4Const.cSubscribeConversation,
          [
            {..._sessionsIndexScope, 'sessionId': sessionId}
          ],
          timeout: const Duration(seconds: 60));
      final ackMap = ack is Map ? ack : const {};
      state.subscriptionId =
          (ackMap['ack'] as Map?)?['subscriptionId']?.toString();
      state.logEpoch =
          (ackMap['ack'] as Map?)?['logEpoch']?.toString();
      _logLine('subscribe $sessionId → ${state.subscriptionId}');
    } catch (e) {
      _logLine('subscribe $sessionId 失败：$e');
      _eventsController.add(AgentErrorEvent(sessionId, '$e'));
    }
  }

  @override
  Future<void> closeSession(String sessionId) async {
    final state = _v4Sessions.remove(sessionId);
    final sub = state?.subscriptionId;
    if (sub != null) {
      try {
        await _channel?.call(
            ZChannel.zcodeAgent,
            V4Const.cUnsubscribeConversation,
            [
              {..._sessionsIndexScope, 'subscriptionId': sub}
            ],
            timeout: const Duration(seconds: 10));
      } catch (_) {}
    }
    _convListenCancels.remove(sessionId)?.call();
  }

  @override
  Future<List<AgentTurn>> history(String sessionId, {int limit = 100}) async {
    final state = _v4Sessions[sessionId];
    if (state == null) return const [];
    final out = <AgentTurn>[];
    for (final r in state.rows) {
      switch (r.kind) {
        case V4RowKind.userInput:
          out.add(AgentTurn(role: 'user', text: r.text));
        case V4RowKind.assistantText:
          out.add(AgentTurn(role: 'assistant', text: r.text));
        case V4RowKind.toolCall:
          out.add(AgentTurn(role: 'assistant', text: '', toolCalls: [
            AgentToolCall(
                callId: r.toolCallId ?? '',
                toolName: r.toolName ?? '?',
                summary: r.inputText,
                rawOutput: r.outputText),
          ]));
        default:
          break;
      }
    }
    return out;
  }

  /// 命令发送（CAS：stale 用 revisionAtDecision 回填 ≤4 次）。
  /// 复测 #10：通道面 = `sendConversationCommandV4`（[{...scope, envelope}]）。
  Future<void> _command(String sessionId, String type,
      Map<String, dynamic> payload) async {
    final state = _v4Sessions[sessionId];
    final sender = V4CasSender(
      send: (envelope) async {
        final result = await _channel?.call(
            ZChannel.zcodeAgent,
            V4Const.cSendCommand,
            [
              {..._sessionsIndexScope, 'envelope': envelope}
            ],
            timeout: const Duration(seconds: 30));
        return V4CommandAck(result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{});
      },
      currentRevision: state?.revision ?? 0,
    );
    final ack = await sender.run(
        commandId: _newCommandId(),
        clientId: _ensureClientId(),
        sessionId: sessionId,
        type: type,
        payload: payload,
        workspace: _v4WorkspaceOf());
    if (!ack.ok) {
      throw V4RpcError('命令 $type 失败：${ack.status} ${ack.message ?? ''}');
    }
  }

  @override
  Future<void> sendMessage(String sessionId, String text,
      {List<PendingAttachment>? attachments}) async {
    if (_activeWorkspaceKey == null) throw StateError('workspace 未就绪');
    // 无会话 → createSession（sessionId 可为 null，§20）
    final isNew = sessionId.isEmpty;
    if (isNew) {
      await _command('', V4Commands.createSession,
          V4Commands.createSessionPayload(
              workspaceId: _activeWorkspaceKey!, text: text));
      return;
    }
    await _command(sessionId, V4Commands.sendText,
        V4Commands.sendTextPayload(text));
  }

  @override
  Future<void> queueMessage(String sessionId, String text) async {
    await _command(sessionId, V4Commands.sendText,
        V4Commands.sendTextPayload(text, delivery: 'queue'));
  }

  @override
  Future<void> interrupt(String sessionId) async {
    await _command(sessionId, V4Commands.stop, V4Commands.stopPayload);
  }

  @override
  Future<void> respondApproval(String requestId, ApprovalOption decision) async {
    final sessionId = _sessionOfInteraction(requestId) ?? '';
    await _command(sessionId, V4Commands.resolveInteraction,
        V4Commands.resolveInteractionPayload(requestId,
            optionId: decision.optionId));
  }

  @override
  Future<void> answerQuestion(String requestId, String text) async {
    final sessionId = _sessionOfInteraction(requestId) ?? '';
    await _command(sessionId, V4Commands.resolveInteraction,
        V4Commands.resolveInteractionPayload(requestId, freeText: text));
  }

  String? _sessionOfInteraction(String interactionId) {
    for (final s in _v4Sessions.values) {
      if (s.pendingInteractions.any((i) => i.interactionId == interactionId)) {
        return s.sessionId;
      }
    }
    return _v4Sessions.keys.firstOrNull;
  }

  /// 模型/思考等级切换（§20：三字段全必填；thought 取 thoughtLevels）。
  @override
  Future<void> switchModel(String sessionId,
      {String? provider, String? model, String? thought}) async {
    final cfg = _v4Sessions[sessionId]?.config;
    final p = provider ?? cfg?['provider']?.toString() ?? '';
    final m = model ?? cfg?['model']?.toString() ?? '';
    final t = thought ?? cfg?['thought']?.toString() ?? 'off';
    await _command(sessionId, V4Commands.switchModelConfig,
        V4Commands.switchModelConfigPayload(provider: p, model: m, thought: t));
  }

  /// 当前会话 config（模型切换 UI 数据源：provider/model/thought/thoughtLevels）。
  Map<String, dynamic>? sessionConfig(String sessionId) =>
      _v4Sessions[sessionId]?.config;

  /// 队列操作（消息排队面板）。
  Future<void> sendQueuedNow(String sessionId, String queueItemId) =>
      _command(sessionId, V4Commands.sendQueuedNow, {'queueItemId': queueItemId});

  Future<void> deleteQueueItem(String sessionId, String queueItemId) =>
      _command(sessionId, V4Commands.deleteQueueItem, {'queueItemId': queueItemId});

  Future<void> setAutoDrain(String sessionId, bool autoDrain) =>
      _command(sessionId, V4Commands.setAutoDrain, {'autoDrain': autoDrain});

  /// 终止后台任务。
  Future<void> cancelBackgroundWork(String sessionId, String workId) =>
      _command(sessionId, V4Commands.cancelBackgroundWork, {'workId': workId});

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
    if (d != null) {
      _devices[deviceId] =
          ZcodeDeviceMeta(deviceId: d.deviceId, label: label, host: d.host);
    }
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
    await _loadJwt();
    await _connectRelay(sid);
  }

  @override
  Future<void> forgetDevice(String deviceId) async {
    await _vault?.deleteNamespace('zcode/$deviceId');
    _devices.remove(deviceId);
    if (_activeDeviceId == deviceId) {
      _activeDeviceId = null;
      _jwt = null;
      await _relay?.disconnect();
      _resetBridge();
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
    _v4Sessions.clear();
    _jwt = null;
    _setStatus(const AdapterStatus(
        auth: AuthState.unauthenticated, link: LinkState.disconnected));
  }

  List<String> debugLog() => List.unmodifiable(_logLines);

  @override
  Future<void> dispose() async {
    _disposed = true;
    _v4Watchdog?.cancel();
    _downgradeTimer?.cancel();
    await _frameSub?.cancel();
    await _stateSub?.cancel();
    await _relay?.dispose();
    _statusN.dispose();
    await _eventsController.close();
    super.dispose();
  }
}

class V4RpcError implements Exception {
  V4RpcError(this.message);
  final String message;
  @override
  String toString() => 'V4RpcError: $message';
}

/// terminal JWT 注入包装（relay token 获取）。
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

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
