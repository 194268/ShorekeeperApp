import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
///    initializeConversationV4（裸 clientHello）→ zcode-task.listTasks（会话列表主来源）
///    → subscribeSessionsIndexV4（活性，可选）→ subscribeConversationV4 → sendConversationCommandV4）
/// ③ 事件 onDynamicSessionsIndexFrame / onDynamicConversationFrame →
///    wire 帧（complete/fragment）→ topic 帧 → 行状态 → 统一事件流。
///
/// 复测 #10：「远控已接但看不到会话」根因 = 桥内逻辑面发的是裸 JSON-RPC，
/// 桌面桥期望通道 RPC（`v4/*` 方法表是桌面网关→运行时的内部面）。
/// 已对齐三个独立参照：官方 Web 远控页提取、鸿蒙原生栈、社区 zcode_remote。
///
/// 复测「已连接 relay 但尚无会话」根因链（桌面 main bundle 实证）：
/// - 桌面端 `handleMessage` 只在**自己**进入 paired 后才处理终端 data 帧，而它靠
///   ~5s 心跳才知道已配对 —— 旧实现在 auth_ack 一到就发一次 bootstrap-request
///   然后永不重发，几乎必然被丢弃；现在**由进入 paired 驱动引导并带重试**；
/// - 重连/重配对后不重新引导；relay 客户端不认 `pair_status_ack`；
/// - ChannelClient 的 InitializeCompleter 懒创建，每个通道调用都等到超时；
/// - `workspaceKey` 取了列表项里不存在的字段（应 identity?.trim() || path 现算）；
/// - sessions-index 在 `existing-only` 下无运行时直接抛错，且没有任务列表兜底。
///
/// JWT：z.ai OAuth（docs/phase0/09）取得后注入并加密持久化；
/// terminal token（60s 一次性）每次连接现取现用。
class ZcodeAdapter extends ChangeNotifier implements AgentAdapter {
  /// [socketFactory] / [tokenProvider] 仅供测试注入（假 relay + 假桌面端跑完整引导链）。
  ZcodeAdapter({this.socketFactory, this.tokenProvider});

  final Future<RelaySocket> Function(Uri url)? socketFactory;
  final TerminalTokenProvider? tokenProvider;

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

  /// 复测 #15 项 1a：订阅成功时刻 + snapshot 是否已到（看门狗 8s 强制 resync）。
  DateTime? _indexSubscribedAt;
  bool _indexSnapshotSeen = false;
  void Function()? _indexListenCancel;
  void Function()? _convListenCancel;
  Timer? _v4Watchdog;
  String? _clientId;

  /// 终端页会话 id：每次 relay 连接生成一次，之后**保持不变**
  /// （桌面 `ensureTerminalOwner`：换 id = 终止旧终端归属 + 作废当前桥）。
  String _terminalClientSessionId = '';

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
    // relay 异常文本可能带 ?token=…（60s 一次性 terminal token）—— 落日志前打码
    final safe = m.replaceAll(RegExp(r'token=[^&"\s]+'), 'token=***');
    _logLines.add('${DateTime.now().toIso8601String()} $safe');
    if (_logLines.length > 500) _logLines.removeRange(0, 100);
    _log?.line('zcode', safe);
  }

  /// relay 状态名（诊断面板）。
  String get relayStateName => _relay?.state.name ?? 'none';

  /// 会话行数（诊断面板）。
  int get sessionRowCount => _sessionRows.length;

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
    return _connectRelay(sid, mid: await _storedMid());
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
    final r = await _connectRelay(sid, mid: pair.mid);
    if (r.ok) {
      _devicesRefresh();
    }
    return r;
  }

  Future<void> _devicesRefresh() async {
    await _loadDeviceMeta();
    notifyListeners();
  }

  /// relay 连接。配对后的引导（bootstrap → bridge → 握手 → 列表）由
  /// `_wireRelay` 的状态监听在**进入 paired 时**触发，并带重试。
  /// [mid] = 配对 URL 的设备 mid（WS 入口 `&mid=` 契约参数）。
  Future<AuthResult> _connectRelay(String sid, {String? mid}) async {
    _lastSid = sid;
    try {
      final relay = _relayOf();
      relay.deviceMid = mid ?? await _storedMid();
      if (_terminalClientSessionId.isEmpty) _terminalClientSessionId = _newId('term');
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
      // auth_ack 到手：paired / waiting 由状态监听统一呈现并推进引导。
      // 这里不再抢发 bootstrap-request —— 桌面端此刻通常还没进入 paired，
      // 会静默丢弃终端 data 帧（复测「已连接 relay 但尚无会话」的根因）。
      _logLine('relay connect → ${relay.state}');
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
    final r = await _connectRelay(sid, mid: await vault.readSecret(ns, 'mid'));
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
      tokenProvider: tokenProvider ?? _JwtInjectionProvider(this),
      socketFactory: socketFactory,
      onLog: _logLine,
    );
  }

  /// 最近一次 relay 连接的配对 sid（前台恢复自愈用）。
  String? _lastSid;

  /// 设备命名空间里的配对 mid（restore/resume 路径用；登录路径直接带 PairUrl.mid）。
  Future<String?> _storedMid() async =>
      await _vault?.readSecret('zcode/${_activeDeviceId ?? ''}', 'mid');

  /// 复测 #12 —— 前台恢复入口（AppRoot 生命周期 resumed 时调用）：
  /// 「切出 App 再回来连不上」的根因 = 后台期间 socket 被系统挂断后，
  /// relay 状态机停在 terminal failed / kicked，旧实现永不自愈。
  /// 现在按当前状态决定：健康链路不动；其余立即重连（清踢出节流）。
  Future<void> resumeLink() async {
    if (_disposed || _statusN.value.auth == AuthState.unauthenticated) return;
    final relay = _relay;
    if (relay == null) {
      // 从未连过但已有固定配置 → 静默恢复一次（如启动后立即切出再回来）
      if (_statusN.value.link == LinkState.disconnected) {
        final sid = _lastSid ??
            await _vault?.readSecret(
                'zcode/${_activeDeviceId ?? ''}', 'sid');
        if (sid != null && sid.isNotEmpty) {
          await _connectRelay(sid, mid: await _storedMid());
        }
      }
      return;
    }
    relay.resumeIfNeeded();
  }

  /// 随机 id：`<prefix>-<base64url>`，字符集满足桌面 `me`（^[A-Za-z0-9._~-]+$）。
  String _newId(String prefix, [int bytes = 12]) {
    final b = base64Url.encode(List.generate(bytes, (_) => _math.nextInt(256)));
    return '$prefix-${b.replaceAll(RegExp('[^A-Za-z0-9._~-]'), '')}';
  }

  String _rid() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36) + _math.nextInt(999).toString();

  String _ensureClientId() =>
      _clientId ??= 'sk-${_math.nextInt(0x7FFFFFFF).toRadixString(36)}';

  String _newBridgeSessionId() => _newId('bridge');

  String _newCommandId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_math.nextInt(0xFFFFF).toRadixString(36)}';

  // ---- relay 帧路由 ----

  /// 协议步骤诊断（ZCode Shell 诊断面板直接展示；排障时用户可照读）。
  final List<ZcodeLinkStep> _linkSteps = [];
  String _linkPhase = 'idle';
  String? _linkPhaseDetail;

  /// 引导代数：每次重新配对 +1，旧的异步引导流程凭它自行失效。
  int _linkGen = 0;
  int _bridgeGeneration = 0;
  String? _activeTaskId;
  String? _connectionId;

  /// ack 之前到达的会话索引帧 / 会话帧（订阅确认后回放）。
  final Map<String, List<Map<String, dynamic>>> _stagedConvFrames = {};

  /// 桥登记之前到达的 rpc-frame（宿主 Initialize 可能早于 ready 处理）。
  final Map<String, List<Map<String, dynamic>>> _pendingBridgePayloads = {};

  /// relay 请求-响应（官方 web `k()` 同款：每个待决 matcher 试配每个 payload，
  /// 响应不保证回显 requestId）。
  final Map<String, Completer<Map<String, dynamic>>> _pendingRequests = {};
  final Map<String, bool Function(Map<String, dynamic>)> _matchers = {};

  /// 引导链步骤（最近 16 条）：relay → bootstrap → bridge → handshake → tasks。
  List<ZcodeLinkStep> get linkSteps => List.unmodifiable(_linkSteps);

  /// 当前阶段：idle / relay / bootstrap / bridge / handshake / ready / failed。
  String get linkPhase => _linkPhase;
  String? get linkPhaseDetail => _linkPhaseDetail;

  void _step(String name, ZcodeLinkState state, [String? detail]) {
    _linkSteps
        .add(ZcodeLinkStep(name, state, detail ?? '', DateTime.now()));
    if (_linkSteps.length > 16) {
      _linkSteps.removeRange(0, _linkSteps.length - 16);
    }
    _logLine('[$name] ${state.name}${detail == null ? '' : '：$detail'}');
    notifyListeners();
  }

  void _phase(String phase, [String? detail]) {
    _linkPhase = phase;
    _linkPhaseDetail = detail;
    notifyListeners();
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
          _downgradeTimer?.cancel();
          _downgradeTimer = null;
          _setStatus(cur.copyWith(
              auth: AuthState.authenticated,
              link: LinkState.connected,
              detail: '已配对，正在引导工作区…'));
          // 复测根因修复：引导由「进入 paired」驱动（首配与重配都走这里），
          // 不再在 auth_ack 一到就发一次然后永不重发。
          _onPaired();
        case RelayState.waitingPair:
        case RelayState.reconnecting:
        case RelayState.connecting:
        case RelayState.authenticating:
          if (cur.link != LinkState.connected) {
            _setStatus(cur.copyWith(
                link: LinkState.connecting,
                detail: s == RelayState.waitingPair ? '等待桌面端确认配对…' : null,
                clearDetail: s != RelayState.waitingPair));
            return;
          }
          // 曾配对后掉线：桥立即作废（桌面端把终端移回 waiting 期间桥不可用），
          // 状态条按迟滞再降级以免横跳。
          _resetBridge();
          _phase('relay', '链路抖动，等待重新配对…');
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
          _resetBridge();
          // 契约：首次被踢 2~5s 后换 token 重试一次；60s 内再次被踢 → 停止
          // 自动重连（transport 置 kicked）。前者按「自动重试中」呈现，后者
          // 明示需关闭占用方；回前台（resumeLink）会清节流立即重试一次。
          final kicks = _relay?.kickRetries ?? 1;
          final retrying = _relay?.kickAutoRetryScheduled ?? false;
          _phase('relay', retrying
              ? '配对被其他终端占用，即将自动重试（第 $kicks 次）'
              : '配对被其他终端占用，已暂停自动重连');
          _setStatus(cur.copyWith(
              link: retrying ? LinkState.connecting : LinkState.disconnected,
              clearDetail: true,
              detail: retrying
                  ? '配对被其他终端占用——2~5 秒后自动重试'
                  : '配对被其他终端占用——关闭其他远控页面后，回前台或点重连恢复'));
        case RelayState.authRequired:
          _downgradeTimer?.cancel();
          _downgradeTimer = null;
          _resetBridge();
          _phase('failed', '需要 z.ai 登录');
          _setStatus(cur.copyWith(
              auth: AuthState.expired,
              link: LinkState.disconnected,
              clearDetail: true,
              detail: '需要 z.ai 登录（注入 JWT）'));
        case RelayState.failed:
          _downgradeTimer?.cancel();
          _downgradeTimer = null;
          _resetBridge();
          final f = _relay?.lastFailure;
          // 复测 #14 项 3：配对过的链路在 failed 后由 relay 以 30s 周期
          // 慢速自愈（回前台立即重试）——呈现上说明这一点；仅「从未配对
          // 成功」的等待超时（invalid-mobile-connection）真正等用户动作。
          final autoRetry = _relay?.wasPaired ?? false;
          final msg = f?.message ?? '连接失败';
          _phase('failed', msg);
          _setStatus(cur.copyWith(
              link: autoRetry ? LinkState.connecting : LinkState.disconnected,
              clearDetail: true,
              detail: autoRetry ? '$msg——30 秒后自动重试（回前台立即重试）' : msg));
        case RelayState.disconnected:
          _downgradeTimer?.cancel();
          _downgradeTimer = null;
          _resetBridge();
          _phase('idle');
          _setStatus(cur.copyWith(link: LinkState.disconnected));
      }
    });
  }

  /// 入站 relay 帧。
  void _onRelayFrame(RelayFrame f) {
    switch (f.type) {
      case 'data':
        final payload = f.payload;
        if (payload == null) return;
        _dispatchRelayPayload(payload);
      case 'error':
        _logLine('relay error ${f.errorCode}：${f.raw['message']}');
      default:
        break;
    }
  }

  void _dispatchRelayPayload(Map<String, dynamic> payload) {
    final zt = payload['zcode_type']?.toString() ?? '';
    // rpc-frame 高频且必须严格按序处理：不经过请求匹配
    if (zt == 'rpc-frame') {
      _ingestRpcFrame(payload);
      return;
    }
    if (zt == 'rpc-frame-ack') return; // 桌面确认已收到我方逻辑消息（流控）

    // ① 待决请求（bootstrap / bridge-open …）
    final done = <String>[];
    _matchers.forEach((id, m) {
      final c = _pendingRequests[id];
      if (c != null && !c.isCompleted && m(payload)) {
        done.add(id);
        c.complete(payload);
      }
    });
    for (final id in done) {
      _matchers.remove(id);
      _pendingRequests.remove(id);
    }

    // ② 其余类型
    switch (zt) {
      case 'bootstrap-response':
      case 'workspace-list-response':
      case 'workspace-bridge-ready':
      case 'workspace-bridge-error':
        break; // 已由请求匹配处理
      case 'workspace-list-updated':
        final result = payload['result'];
        final list = result is Map ? result['workspaces'] : null;
        _logLine('workspace list updated: ${list is List ? list.length : '?'}');
      case 'bridge-degraded':
        _handleBridgeDegraded(
            '${payload['reasonCode'] ?? payload['reason'] ?? 'degraded'}');
      case 'workspace-reconnect-response':
        _logLine('reconnect response: ${payload['success']}');
      case 'notification':
        _onNotificationPush(payload);
      case 'app-error':
        _step('relay', ZcodeLinkState.failed,
            '桌面端拒绝：${payload['reason']} ${payload['error'] ?? ''}');
      case 'mobile-task-view-update':
        break;
      default:
        _logLine('data zcode_type=$zt');
    }
  }

  void _sendControl(Map<String, dynamic> payload) {
    final sent = _relay?.sendData(payload) ?? false;
    if (!sent) _logLine('→ ${payload['zcode_type']}（未配对，已排队）');
  }

  Future<Map<String, dynamic>> _requestRelay(
    Map<String, dynamic> payload,
    bool Function(Map<String, dynamic>) match, {
    Duration timeout = const Duration(seconds: 10),
  }) {
    final id = _rid();
    payload['requestId'] = id;
    final c = Completer<Map<String, dynamic>>();
    _matchers[id] = match;
    _pendingRequests[id] = c;
    _sendControl(payload);
    return c.future.timeout(timeout, onTimeout: () {
      _matchers.remove(id);
      _pendingRequests.remove(id);
      throw TimeoutException('${payload['zcode_type']} $id 超时');
    });
  }

  // ---- 引导链：paired → bootstrap → bridge → handshake → 列表 ----

  /// 桌面端只在**自己**进入 paired 后才处理终端的 data 帧，而它是靠心跳轮询
  /// 得知配对的（桌面日志实测比终端晚最多 ~10s）。所以 bootstrap 必须在
  /// 终端 paired 之后发，并**带重试**直到拿到 bootstrap-response。
  void _onPaired() {
    final gen = ++_linkGen;
    _resetBridge();
    _relay?.clearOutboundQueue();
    unawaited(_runBootstrap(gen));
  }

  Future<void> _runBootstrap(int gen) async {
    bool alive() => !_disposed && gen == _linkGen;
    _phase('bootstrap');
    Map<String, dynamic>? boot;
    var attempt = 0;
    while (alive() && attempt < 10) {
      attempt++;
      try {
        boot = await _requestRelay(
            {
              'zcode_type': 'bootstrap-request',
              // 稳定的终端页会话 id：桌面 `ensureTerminalOwner` 以它登记终端归属，
              // **每次换新 id 会终止旧归属并作废当前桥**（bridge-degraded
              // terminal-owner-ended）——重试必须复用同一个。
              'terminalClientSessionId': _terminalClientSessionId,
            },
            (p) => p['zcode_type'] == 'bootstrap-response',
            timeout: const Duration(seconds: 4));
        break;
      } on TimeoutException {
        _logLine('bootstrap 第 $attempt 次无响应（桌面端刚配对时需数秒才进入 paired，期间丢弃终端请求）→ 重试');
      }
    }
    if (!alive()) return;
    final result = boot?['result'];
    final workspaces = <Map<String, dynamic>>[
      if (result is Map && result['workspaces'] is List)
        for (final w in result['workspaces'] as List)
          if (w is Map) Map<String, dynamic>.from(w),
    ];
    if (boot == null || result is! Map) {
      _step('bootstrap', ZcodeLinkState.failed, '桌面端 $attempt 次未响应引导请求');
      _phase('failed', '桌面端未响应引导请求——请确认桌面端远控已开启后重连');
      _setStatus(_statusN.value.copyWith(clearDetail: true, detail: '桌面端未响应引导请求（请在桌面端重开远控后重连）'));
      return;
    }
    _step('bootstrap', ZcodeLinkState.ok, '${workspaces.length} 个工作区（第 $attempt 次成功）');
    if (workspaces.isEmpty) {
      _phase('failed', '桌面端没有打开的工作区');
      _setStatus(_statusN.value.copyWith(clearDetail: true, detail: '桌面端没有打开的工作区——在桌面端打开一个文件夹后再试'));
      return;
    }
    // 复测 #15 项 1a/2：**全部工作区**留档——侧边栏工作区选择器的数据源
    // （桌面会话按工作区隔离，只桥一个工作区 = 只能看到它的会话；
    // 切换 = 断开当前桥 → 对新工作区重开桥 → 重新引导列表）。
    _workspaces = workspaces;
    // #18 项 4：选工作区——**用户上次的显式选择**（按设备持久化）优先于
    // 桌面 activeWorkspace：桌面经常停在草稿工作区（draft-*），旧实现跟着
    // activeWorkspace 走 = 用户没选就自动进了分支/草稿工作区。兜底顺序：
    // 用户选择 → 桌面 active → 第一个非草稿可桥接 → 第一个可桥接。
    final initial = result['initialViewState'];
    final preferredKey = initial is Map
        ? initial['activeWorkspaceKey']?.toString()
        : null;
    _activeTaskId = initial is Map ? initial['activeTaskId']?.toString() : null;
    final savedKey = await _loadSavedWorkspaceKey();
    Map<String, dynamic>? ws;
    for (final w in workspaces) {
      if (_canBridge(w) && zcodeWorkspaceKey(w) == savedKey) {
        ws = w;
        break;
      }
    }
    if (ws != null) {
      _logLine('workspace（用户上次选择）→ ${ws['label'] ?? zcodeWorkspaceKey(ws)}');
    } else {
      for (final w in workspaces) {
        if (_canBridge(w) && zcodeWorkspaceKey(w) == preferredKey) {
          ws = w;
          break;
        }
      }
      if (ws == null) {
        for (final w in workspaces) {
          if (_canBridge(w) && !isDraftWorkspace(w)) {
            ws = w;
            break;
          }
        }
      }
      ws ??= workspaces.firstWhere(_canBridge, orElse: () => workspaces.first);
    }
    _activeWorkspace = ws;
    _activeWorkspaceKey = zcodeWorkspaceKey(ws);
    _logLine('workspace → ${ws['label'] ?? _activeWorkspaceKey}（key=$_activeWorkspaceKey）');
    await _openBridge(gen);
  }

  /// #18 项 4：草稿/会话型工作区识别（桌面为临时对话开的 worktree，
  /// workspacePurpose='conversation' 或路径落在 .zcode\workspace\draft-*）。
  static bool isDraftWorkspace(Map<String, dynamic> w) {
    if (w['workspacePurpose']?.toString() == 'conversation') return true;
    final path = w['workspacePath']?.toString() ?? '';
    return path.contains(RegExp(r'\.zcode[\\/]workspace[\\/]draft-'));
  }

  /// #18 项 4：用户显式选择的工作区按设备持久化（shared_preferences，
  /// 非敏感元数据；自动选择不写——只有用户在 sheet 里点选才落盘）。
  static const _wsPrefPrefix = 'zcode.workspace.last.';
  String? get _wsPrefKey =>
      _activeDeviceId == null ? null : '$_wsPrefPrefix$_activeDeviceId';

  Future<String?> _loadSavedWorkspaceKey() async {
    final key = _wsPrefKey;
    if (key == null) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveWorkspaceKey(String key) async {
    final prefKey = _wsPrefKey;
    if (prefKey == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, key);
    } catch (_) {}
  }

  /// 引导拿到的桌面工作区全集（复测 #15 项 1a：工作区选择器数据源）。
  List<Map<String, dynamic>> _workspaces = const [];
  List<Map<String, dynamic>> get workspaces => _workspaces;

  /// 当前桥接的工作区（侧边栏工作区选择器回显）。
  Map<String, dynamic>? get activeWorkspace => _activeWorkspace;

  /// 当前桥接工作区的 key（Shell 检测工作区切换用）。
  String? get activeWorkspaceKey => _activeWorkspaceKey;

  /// 切换工作区（复测 #15 项 1a/2）：换目标 → 桥重开（新桥代数使旧流程
  /// 自毁）→ 引导链对新工作区重跑（bootstrap 不需要重发——桌面工作区列表
  /// 不变；直接 _openBridge → _afterBridge 重新拉列表/订阅）。
  Future<void> switchWorkspace(Map<String, dynamic> ws) async {
    final key = zcodeWorkspaceKey(ws);
    if (key.isEmpty || key == _activeWorkspaceKey) return;
    if (!_canBridge(ws)) {
      throw StateError('该工作区缺少 identity/remoteSessionId，无法从手机桥接');
    }
    _logLine('workspace switch → ${ws['label'] ?? key}');
    _activeWorkspace = ws;
    _activeWorkspaceKey = key;
    // #18 项 4：显式选择落盘——此后重连/重启都回这里，不再跟桌面 active 跑
    await _saveWorkspaceKey(key);
    // 换工作区后旧工作区的行缓存与 V4 会话态全部作废
    //（_v4Sessions 不清的话 _resubscribeConversations 会把旧工作区的
    // sessionId 拿到新 scope 下重订——桌面必拒，徒增 AgentErrorEvent 噪声）
    _sessionRows.clear();
    _taskIds.clear();
    _v4Sessions.clear();
    _linkGen++;
    final gen = _linkGen;
    unawaited(_openBridge(gen));
  }

  /// 本地分支列表（复测 #15 项 2：分支选择，git 通道在移动桥白名单内）。
  /// 返回 (分支名列表, 错误文案)；桌面未装 git / 非仓库时给精确错误。
  Future<(List<String>, String?)> listBranches() async {
    final ws = _activeWorkspace;
    final path = ws?['workspacePath']?.toString() ?? '';
    if (path.isEmpty) return (<String>[], '当前工作区没有本地路径');
    final (r, err) = await _serviceCallE(ZChannel.git, 'getLocalBranches', [
      {'workspacePath': path}
    ], const Duration(seconds: 10));
    if (err != null) return (<String>[], err);
    final out = <String>[];
    if (r is Map) {
      final branches = r['branches'];
      if (branches is List) {
        for (final b in branches) {
          if (b is Map && b['name'] != null) {
            out.add(b['name'].toString());
          } else if (b is String) {
            out.add(b);
          }
        }
      }
      final head = r['headRefName']?.toString() ?? r['head']?.toString();
      if (head != null && head.isNotEmpty && !out.contains(head)) {
        out.insert(0, head);
      }
    }
    return (out, out.isEmpty ? '桌面端未返回分支（非 git 仓库或 git 不可用）' : null);
  }

  /// 切换分支（git.switchBranch{workspacePath,targetBranchName}，尽力而为）。
  Future<void> switchBranch(String branch) async {
    final ws = _activeWorkspace;
    final path = ws?['workspacePath']?.toString() ?? '';
    if (path.isEmpty) throw StateError('当前工作区没有本地路径');
    final (_, err) = await _serviceCallE(ZChannel.git, 'switchBranch', [
      {'workspacePath': path, 'targetBranchName': branch}
    ], const Duration(seconds: 15));
    if (err != null) throw StateError(err);
  }

  // ---- 斜杠命令（复测 #15 项 2：workspace-config 订阅）----

  /// workspace-config 推送的 slashCommands（name/description 投影）。
  final List<Map<String, String>> _slashCommands = [];
  List<Map<String, String>> get slashCommands => List.unmodifiable(_slashCommands);
  void Function()? _wsConfigListenCancel;
  String? _wsConfigSubscription;

  Future<void> _subscribeWorkspaceConfig(int gen) async {
    final ch = _channel;
    if (ch == null) return;
    _wsConfigListenCancel?.call();
    _wsConfigListenCancel = ch.addEventListener(
        ZChannel.zcodeAgent, V4Const.eWorkspaceConfigFrame, _onWorkspaceConfigFrame,
        arg: _sessionsIndexScope);
    try {
      final ack = await ch.call(ZChannel.zcodeAgent, V4Const.cSubscribeWorkspaceConfig,
          [_sessionsIndexScope], timeout: const Duration(seconds: 60));
      final ackMap = ack is Map ? ack : const {};
      _wsConfigSubscription =
          (ackMap['ack'] as Map?)?['subscriptionId']?.toString();
      _logLine('workspace-config sub=$_wsConfigSubscription');
    } catch (e) {
      _logLine('workspace-config 订阅失败（斜杠命令面板退化为静态表）：$e');
    }
  }

  void _onWorkspaceConfigFrame(Object? data) {
    if (data is! Map) return;
    final wire = Map<String, dynamic>.from(data);
    Map<String, dynamic>? inner;
    if (wire['kind'] == 'complete' && wire['frame'] is Map<String, dynamic>) {
      inner = wire['frame'] as Map<String, dynamic>;
    } else if (wire['kind'] == 'fragment') {
      inner = _wireAssembler.ingest(wire);
    }
    if (inner == null) return;
    if (_wsConfigSubscription != null &&
        inner['subscriptionId'] != _wsConfigSubscription) {
      return;
    }
    final payload = inner['payload'];
    Map<String, dynamic>? config;
    if (payload is Map) {
      final p = Map<String, dynamic>.from(payload);
      // §5.4：snapshot = mJ{…,config:fJ}；delta = {op:"config.updated",config:fJ}；
      // fJ = {configOptions,slashCommands}
      if (p['kind'] == 'snapshot') {
        final s = p['snapshot'];
        if (s is Map) {
          final cfg = s['config'];
          if (cfg is Map) config = Map<String, dynamic>.from(cfg);
        }
      } else if (p['op'] == 'config.updated') {
        final c = p['config'];
        if (c is Map) config = Map<String, dynamic>.from(c);
      }
    }
    final cmds = config?['slashCommands'];
    if (cmds is List) {
      final out = <Map<String, String>>[];
      for (final c in cmds) {
        if (c is! Map) continue;
        final name = c['name']?.toString() ?? c['id']?.toString() ?? '';
        if (name.isEmpty) continue;
        out.add({
          'name': name,
          'description': c['description']?.toString() ?? c['hint']?.toString() ?? '',
        });
      }
      _slashCommands
        ..clear()
        ..addAll(out);
      notifyListeners();
    }
  }

  /// 远程工作区必须同时具备 identity 与 remoteSessionId 才能开桥（官方 web `canBridge`）。
  bool _canBridge(Map<String, dynamic> w) {
    if (w['kind'] != 'remote') return true;
    return (w['workspaceIdentity']?.toString().trim().isNotEmpty ?? false) &&
        (w['remoteSessionId']?.toString().trim().isNotEmpty ?? false);
  }

  /// 开桥：workspace-bridge-open → ready（bridge 身份以 ready 回显为准）→
  /// 挂通道客户端 → 回放提前到达的 rpc-frame → 握手与列表。
  Future<void> _openBridge(int gen, {String? recoveryId}) async {
    bool alive() => !_disposed && gen == _linkGen;
    final key = _activeWorkspaceKey;
    if (key == null) return;
    _phase('bridge', recoveryId == null ? null : '桥重建中…');
    final bridgeSessionId = _newBridgeSessionId();
    final generation = ++_bridgeGeneration;
    _pendingBridgePayloads.remove(bridgeSessionId);
    _step('bridge', ZcodeLinkState.pending, 'open $key');
    Map<String, dynamic> res;
    try {
      res = await _requestRelay({
        'zcode_type': 'workspace-bridge-open',
        if (_terminalClientSessionId.isNotEmpty)
          'terminalClientSessionId': _terminalClientSessionId,
        'bridgeSessionId': bridgeSessionId,
        'bridgeGeneration': generation,
        'recoveryId': ?recoveryId,
        'workspaceKey': key,
        'taskId': ?_activeTaskId,
      }, (p) {
        final t = p['zcode_type'];
        return (t == 'workspace-bridge-ready' || t == 'workspace-bridge-error') &&
            p['bridgeSessionId'] == bridgeSessionId;
      }, timeout: const Duration(seconds: 30));
    } on TimeoutException {
      if (!alive()) return;
      _step('bridge', ZcodeLinkState.failed, '开桥 30s 无响应');
      _phase('failed', '桌面端未响应开桥请求');
      return;
    }
    if (!alive()) return;
    if (res['zcode_type'] == 'workspace-bridge-error') {
      final err = '${res['error'] ?? ''}（${res['reason'] ?? ''}）';
      _step('bridge', ZcodeLinkState.failed, err);
      _phase('failed', '开桥失败：$err');
      _setStatus(_statusN.value.copyWith(clearDetail: true, detail: '桥接失败：$err'));
      return;
    }
    _bridgeSessionId = bridgeSessionId;
    _frameEncoder = RpcFrameEncoder(
      bridgeSessionId: bridgeSessionId,
      bridgeGeneration: res['bridgeGeneration'] as int? ?? generation,
      recoveryId: res['recoveryId']?.toString(),
    );
    _frameAssembler = RpcFrameAssembler(
      onComplete: (bytes, _) => _channel?.handleMessage(bytes),
      onGap: (seq, expected) =>
          _logLine('rpc-frame seq 跳变：$seq（期望 $expected），等待桌面端重传'),
    );
    _channel?.dispose();
    _messageSeq = 0;
    _channel = ChannelClient(sendBody: _sendLogicalBytes, onLog: _logLine);
    _step('bridge', ZcodeLinkState.ok, key);
    // 手机视图状态（桌面端据此显示「手机可以控制当前工作区」）
    _sendControl({
      'zcode_type': 'mobile-view-state-update',
      'viewState': {
        'activeWorkspaceKey': key,
        if (_activeTaskId != null) 'activeTaskId': _activeTaskId,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      'deviceInfo': {'platform': 'android', 'version': '1.0', 'name': '守岸人'},
    });
    // 竞态：ready 之前到达的 rpc-frame（宿主 Initialize 等）回放
    final buffered = _pendingBridgePayloads.remove(bridgeSessionId) ?? const [];
    for (final p in buffered) {
      _ingestRpcFrame(p);
    }
    await _afterBridge(gen);
  }

  /// 通道握手 → 任务列表（主来源）→ 会话索引订阅（活性，可选）→ 重订阅会话。
  Future<void> _afterBridge(int gen) async {
    bool alive() => !_disposed && gen == _linkGen;
    final ch = _channel;
    if (ch == null) return;
    _phase('handshake');
    try {
      final hello = await ch.call(ZChannel.zcodeAgent, V4Const.cHello, [], timeout: const Duration(seconds: 20));
      if (!alive()) return;
      _connectionId = hello is Map ? hello['connectionId']?.toString() : null;
      await ch.call(
          ZChannel.zcodeAgent,
          V4Const.cInitialize,
          [buildClientHello(clientId: _ensureClientId())], timeout: const Duration(seconds: 20));
      if (!alive()) return;
      _step('handshake', ZcodeLinkState.ok, 'connectionId=$_connectionId');
    } catch (e) {
      if (!alive()) return;
      _step('handshake', ZcodeLinkState.failed, '$e');
      _phase('failed', '会话协议握手失败：$e');
      _setStatus(_statusN.value.copyWith(clearDetail: true, detail: '会话协议握手失败：$e'));
      return;
    }
    _sessionsIndexScope = v4Scope(_activeWorkspace ?? const {});
    // 会话帧监听（每桥一个，arg=scope；先挂监听再订阅）
    _convListenCancel?.call();
    _convListenCancel = ch.addEventListener(
        ZChannel.zcodeAgent, V4Const.eConversationFrame, _onConversationWireFrame,
        arg: _sessionsIndexScope);
    // 闲时任务生命周期（复测 #11：移动桥唯一的闲时列表来源）
    _offPeakListenCancel?.call();
    _offPeakListenCancel = ch.addEventListener(ZChannel.zcodeAgent,
        V4Const.eOffPeakLifecycle, _onOffPeakLifecycle,
        arg: _sessionsIndexScope);
    await _refreshTaskList();
    if (!alive()) return;
    // 列表到手即算就绪；活性订阅与已打开会话的重订在后台进行
    _phase('ready', '${_sessionRows.length} 个会话');
    _setStatus(_statusN.value.copyWith(clearDetail: true, detail: '已连接：${_sessionRows.length} 个会话'));
    _startWatchdog();
    unawaited(_subscribeSessionsIndex(gen));
    unawaited(_resubscribeConversations());
    // 复测 #15 项 2：workspace-config（斜杠命令面板数据源），失败不影响主链
    unawaited(_subscribeWorkspaceConfig(gen));
  }

  /// 任务列表 —— 会话列表的**主来源**：`zcode-task.listTasks`（不依赖存活运行时）。
  /// sessions-index 只是活性摘要，且在 `existing-only` 策略下工作区没有运行时
  /// 时订阅直接抛错，不能当唯一来源。
  ///
  /// listTasks 失败（≠ 空列表）→ 退到 `window-controller.listTaskList`。
  Future<void> _refreshTaskList() async {
    final ch = _channel;
    if (ch == null) return;
    final gen = _linkGen;
    final scope = _sessionsIndexScope;
    Future<List<dynamic>?> read(String method) async {
      try {
        final r = await ch.call(ZChannel.zcodeTask, method, [scope], timeout: const Duration(seconds: 12));
        return r is List ? r : const [];
      } catch (e) {
        _logLine('$method 失败：$e');
        return null;
      }
    }

    final results = await Future.wait([
      read('listTasks'),
      read('listPinnedTasks'),
      read('listArchivedTasks'),
    ]);
    if (ch != _channel) return; // 桥已更换
    // 桌面端语义化错误透传（复测 #12：用户要能看到「为什么没有会话」）
    final listErr = results[0] == null;
    Set<String> ids(List<dynamic>? list) => {
          for (final raw in list ?? const [])
            if (raw is Map) '${raw['taskId'] ?? raw['sessionId'] ?? raw['id'] ?? ''}',
        };
    final pinned = ids(results[1]);
    final archived = ids(results[2]);
    String? firstId;
    final seen = <String>{};
    var listed = 0;
    var source = 'zcode-task.listTasks';
    List<dynamic> items = results[0] ?? const [];
    if (results[0] == null) {
      // 备用来源：window-controller.listTaskList（桌面任务搜索同款）
      try {
        final r = await ch.call(ZChannel.windowController, 'listTaskList', [
          {
            'kind': 'active',
            'workspaceScopes': [scope],
            'sortBy': 'updated',
            'limit': 80,
          }
        ], timeout: const Duration(seconds: 12));
        final rawItems = r is Map ? r['items'] : (r is List ? r : null);
        items = rawItems is List ? rawItems : const [];
        source = 'window-controller.listTaskList';
      } catch (e) {
        _logLine('listTaskList 失败：$e');
      }
      if (ch != _channel) return;
    }
    for (final raw in items) {
      if (raw is! Map) continue;
      final id = '${raw['taskId'] ?? raw['sessionId'] ?? raw['id'] ?? ''}';
      // listTasks 可能跨工作区：按 scope 过滤（社区 belongsToWorkspace 同款）
      if (id.isEmpty || !_belongsToWorkspace(raw, scope)) continue;
      final phase =
          (raw['displayStatus'] ?? raw['status'] ?? raw['phase'] ?? '').toString();
      final existing = _sessionRows[id];
      final title = (raw['title']?.toString() ?? '').trim();
      _sessionRows[id] = ZcodeSessionRow(
        sessionId: id,
        title: title.isNotEmpty ? title : existing?.title ?? '(未命名会话)',
        phase: phase.isNotEmpty ? phase : existing?.phase ?? 'unknown',
        lastPreview: raw['lastAssistantPreview']?.toString() ?? existing?.lastPreview,
        lastActivityAt: _msOf(raw['updatedAt'] ?? raw['lastActivityAt']) ??
            existing?.lastActivityAt ??
            DateTime.now(),
        pinned: pinned.contains(id),
        archived: archived.contains(id),
      );
      seen.add(id);
      listed++;
      firstId ??= id;
    }
    // 上次由任务列表给出、这次已不在列表的行 → 移除（会话索引/会话帧建的行不动）
    for (final id in _taskIds) {
      if (!seen.contains(id)) _sessionRows.remove(id);
    }
    _taskIds
      ..clear()
      ..addAll(seen);
    final ok = listed > 0 || (results[0] != null && items.isEmpty);
    _step('tasks', ok ? ZcodeLinkState.ok : ZcodeLinkState.failed,
        '$listed 个任务（$source）${listErr ? '——listTasks 失败（见日志）' : ''}');
    notifyListeners();
    // 复测 #12：列表空且活性订阅也还没建立 → 6s 后补一次（运行时可能刚拉起）
    if (listed == 0 && ok == false) {
      unawaited(Future<void>.delayed(const Duration(seconds: 6)).then((_) async {
        if (!_disposed && gen == _linkGen && _channel == ch) {
          await _refreshTaskList();
        }
      }));
    }
    // 驱动首页/搜索的会话列表刷新（AppController 监听 SessionStateEvent）
    if (firstId != null) {
      _eventsController.add(SessionStateEvent(firstId,
          status: _phaseStatus(_sessionRows[firstId]?.phase),
          title: _sessionRows[firstId]?.title ?? '',
          lastActiveAt: _sessionRows[firstId]?.lastActivityAt ?? DateTime.now()));
    }
  }

  /// 任务列表给出的行 id（下次刷新时用于剔除已删除任务）。
  final Set<String> _taskIds = {};

  /// 时间戳（毫秒或秒）→ DateTime。
  static DateTime? _msOf(Object? v) {
    if (v is! num || v <= 0) return null;
    final ms = v > 1e12 ? v.toInt() : (v * 1000).toInt();
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// 任务行是否属于当前 scope：identity 都有则比 identity，否则比规范化路径。
  bool _belongsToWorkspace(Map raw, Map<String, dynamic> scope) {
    final expectIdentity = scope['workspaceIdentity']?.toString() ?? '';
    final identity = raw['workspaceIdentity']?.toString() ?? '';
    if (identity.isNotEmpty && expectIdentity.isNotEmpty) {
      return identity == expectIdentity;
    }
    final expectPath = scope['workspacePath']?.toString() ?? '';
    final path = raw['workspacePath']?.toString() ?? '';
    if (expectPath.isEmpty || path.isEmpty) return true;
    String norm(String v) {
      final clean = v.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
      return RegExp(r'^[A-Za-z]:/').hasMatch(clean) ? clean.toLowerCase() : clean;
    }
    return norm(expectPath) == norm(path);
  }

  /// 会话索引订阅（活性：运行阶段/待审批/最近回复预览）。可选来源：
  /// 失败每 3s 重试，5 次后放弃（任务列表仍可用）。
  ///
  /// 复测 #12 修复：旧实现固定 `runtimePolicy:'existing-only'`——桌面
  /// `getReadOnlyClient(w, 'existing-only')` 在工作区**没有存活运行时**时
  /// 直接抛错（历史会话全部收尾后必现）→ 活性永远拿不到。现改为首试
  /// **不带 runtimePolicy**（桌面默认 start-if-needed，需要时自动拉起
  /// 只读运行时，与桌面端打开工作区行为一致），失败再退 existing-only。
  Future<void> _subscribeSessionsIndex(int gen) async {
    final ch = _channel;
    if (ch == null) return;
    _indexListenCancel?.call();
    _stagedIndexFrames.clear();
    _indexListenCancel = ch.addEventListener(
        ZChannel.zcodeAgent, V4Const.eSessionsIndexFrame, _onSessionsIndexWireFrame,
        arg: _sessionsIndexScope);
    for (var attempt = 1; attempt <= 5; attempt++) {
      if (_disposed || gen != _linkGen || ch != _channel) return;
      // 第 2 次试 existing-only（避免无谓拉起运行时的兜底路径），其余不带
      final policy =
          attempt == 2 ? 'existing-only' : null;
      try {
        final ack = await ch.call(
            ZChannel.zcodeAgent,
            V4Const.cSubscribeSessionsIndex,
            [
              {
                ..._sessionsIndexScope,
                if (policy != null) 'runtimePolicy': policy,
              }
            ], timeout: const Duration(seconds: 60));
        if (ch != _channel) return;
        final ackMap = ack is Map ? ack : const {};
        final subId = (ackMap['ack'] as Map?)?['subscriptionId']?.toString();
        if (subId == null) throw StateError('missing ack.subscriptionId');
        _sessionsIndexSubscription = subId;
        _indexSeq = 0;
        _indexSubscribedAt = DateTime.now();
        _indexSnapshotSeen = false;
        _indexLogEpoch = (ackMap['ack'] as Map?)?['logEpoch']?.toString();
        _step('sessions-index', ZcodeLinkState.ok,
            'sub=$subId${policy == null ? '' : '（$policy）'}');
        final staged = List<Map<String, dynamic>>.from(_stagedIndexFrames);
        _stagedIndexFrames.clear();
        for (final f in staged) {
          _acceptSessionsIndexFrame(f);
        }
        return;
      } catch (e) {
        final msg = e is ChannelRpcError ? e.message : '$e';
        _logLine('sessions-index 订阅失败（第 $attempt 次${policy == null ? '' : ' [$policy]'}）：$msg');
        if (attempt == 5) {
          _step('sessions-index', ZcodeLinkState.failed,
              '不可用（$msg）——任务列表仍可用');
          // 复测 #12：活性订阅失败时任务列表也可能因运行时未热而空 —— 补一次
          unawaited(Future<void>.delayed(const Duration(seconds: 6))
              .then((_) async {
            if (!_disposed && gen == _linkGen && _channel == ch) {
              await _refreshTaskList();
            }
          }));
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
  }

  Future<void> _resubscribeConversations() async {
    final ids = [
      for (final s in _v4Sessions.values)
        if (s.pendingSubscriptionTopic != null) s.sessionId,
    ];
    for (final id in ids) {
      if (_channel == null) return;
      await openSession(id);
    }
  }

  /// 看门狗：桥就绪但索引订阅未建立 → 重试；订阅建立却**迟迟没有 snapshot**
  /// → 强制 resync（复测 #15 项 1a：只拿到部分会话/零会话的兜底）；60s 无帧
  /// → 刷新任务列表。
  void _startWatchdog() {
    _v4Watchdog?.cancel();
    _v4Watchdog = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_disposed || _linkPhase != 'ready') return;
      if (_sessionsIndexSubscription == null && _channel != null) {
        unawaited(_subscribeSessionsIndex(_linkGen));
      } else if (_sessionsIndexSubscription != null &&
          !_indexSnapshotSeen &&
          _indexSubscribedAt != null &&
          DateTime.now().difference(_indexSubscribedAt!) >
              const Duration(seconds: 8)) {
        _logLine('索引订阅 8s 无 snapshot → 强制 resync');
        unawaited(_resyncSessions());
      } else if (_v4Sessions.values.every((s) =>
          DateTime.now().difference(s.lastFrameAt).inSeconds >= 60)) {
        unawaited(_refreshTaskList());
      }
    });
  }

  void _resetBridge() {
    // 死桥的排队帧（rpc-frame 等）不得在重新配对后重放
    _relay?.clearOutboundQueue();
    _bridgeSessionId = null;
    _frameEncoder = null;
    _frameAssembler = null;
    _channel?.dispose();
    _channel = null;
    _v4Watchdog?.cancel();
    _v4Watchdog = null;
    _indexListenCancel?.call();
    _indexListenCancel = null;
    _convListenCancel?.call();
    _convListenCancel = null;
    _offPeakListenCancel?.call();
    _offPeakListenCancel = null;
    _wsConfigListenCancel?.call();
    _wsConfigListenCancel = null;
    _wsConfigSubscription = null;
    _slashCommands.clear();
    _offPeakTasks.clear();
    _sessionsIndexSubscription = null;
    _indexSubscribedAt = null;
    _indexSnapshotSeen = false;
    _stagedIndexFrames.clear();
    _stagedConvFrames.clear();
    _pendingBridgePayloads.clear();
    // 桥恢复后服务端订阅态已死 —— 全部会话重订阅
    for (final s in _v4Sessions.values) {
      s.subscriptionId = null;
    }
  }

  /// 桥降级（桌面端 bridge-degraded / 我方帧校验失败）：换新身份重开。
  void _handleBridgeDegraded(String reason) {
    if (_bridgeSessionId == null || _linkPhase == 'bridge') return;
    _logLine('bridge degraded: $reason → reopen');
    final gen = _linkGen;
    _resetBridge();
    _phase('bridge', '桥降级（$reason），重建中…');
    unawaited(_openBridge(gen, recoveryId: 'recovery-${_rid()}'));
  }

  // ---- 通道字节 ----

  /// rpc-frame → 组装（累积 ACK 语义）→ 通道体。
  void _ingestRpcFrame(Map<String, dynamic> payload) {
    final id = payload['bridgeSessionId']?.toString();
    final asm = _frameAssembler;
    if (asm == null || id == null || id != _bridgeSessionId) {
      // 桥尚未登记（ready 之前的宿主 Initialize 等）：暂存，登记后回放
      if (id != null && (_pendingBridgePayloads[id]?.length ?? 0) < 64) {
        (_pendingBridgePayloads[id] ??= []).add(payload);
      }
      return;
    }
    if (payload['bridgeGeneration'] != _frameEncoder?.bridgeGeneration) return;
    final int? ack;
    try {
      ack = asm.ingest(payload);
    } on RpcFrameError catch (e) {
      _logLine('rpc-frame 校验失败：$e');
      _handleBridgeDegraded('rpc-frame-invalid');
      return;
    }
    if (ack != null) {
      final enc = _frameEncoder;
      if (enc != null) _sendControl(enc.ackFrame(ack));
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
  }

  // ---- 会话索引 / 会话帧 ----

  /// 事件帧（onDynamicSessionsIndexFrame）→ wire（complete/fragment）→ 内层帧。
  void _onSessionsIndexWireFrame(Object? data) {
    if (data is! Map) return;
    final wire = Map<String, dynamic>.from(data);
    if (wire['topic'] != sessionsIndexTopic(_sessionsIndexScope)) return;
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
    if (sub == null) {
      if (_stagedIndexFrames.length < 50) _stagedIndexFrames.add(inner);
      return;
    }
    if (inner['subscriptionId'] != sub) return;
    final frame = V4SessionsIndexFrame(inner);
    if (frame.isSnapshot) {
      _indexSeq = frame.seqRange?.toSeq ?? _indexSeq;
      _indexLogEpoch = inner['logEpoch']?.toString() ?? _indexLogEpoch;
      _indexSnapshotSeen = true;
      _onSessionsIndexFrame(frame);
      return;
    }
    final range = frame.seqRange;
    if (range != null && range.fromSeq != _indexSeq) {
      _logLine('索引 deltas 序列断裂（from=${range.fromSeq} 本地=$_indexSeq）→ resync');
      unawaited(_resyncSessions());
      return;
    }
    _indexSeq = range?.toSeq ?? _indexSeq;
    _onSessionsIndexFrame(frame);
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
              if (_indexLogEpoch != null)
                'base': {'logEpoch': _indexLogEpoch, 'seq': _indexSeq},
            }
          ], timeout: const Duration(seconds: 30));
    } catch (e) {
      _logLine('resync 失败：$e');
    }
  }

  /// wire 帧（complete/fragment）→ topic 帧 → 会话状态
  /// （会话帧经 onDynamicConversationFrame 事件到达，按 topic 路由）。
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
      final state = _v4Sessions[sessionId];
      if (state == null) return;
      if (state.subscriptionId == null) {
        // 订阅 ack 之前到达的帧：暂存，ack 后回放
        final staged = _stagedConvFrames[sessionId] ??= [];
        if (staged.length < 32) staged.add(inner);
        _logLine('会话帧先于订阅 ack 到达，暂存（${staged.length}）');
        return;
      }
      if (inner['subscriptionId'] != state.subscriptionId) return;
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

  /// 会话状态 → 会话索引行（列表页）。任务列表给的真标题/置顶/归档不回写覆盖。
  void _syncSessionRow(ZcodeV4SessionState s) {
    final existing = _sessionRows[s.sessionId];
    final controlPhase = s.control?['phase']?.toString();
    final fallbackTitle =
        '(会话 ${s.sessionId.substring(0, min(8, s.sessionId.length))})';
    _sessionRows[s.sessionId] = ZcodeSessionRow(
      sessionId: s.sessionId,
      title: existing == null || existing.title.isEmpty
          ? fallbackTitle
          : existing.title,
      phase: (controlPhase == null || controlPhase.isEmpty)
          ? existing?.phase ?? 'unknown'
          : controlPhase,
      lastPreview: existing?.lastPreview,
      lastActivityAt: DateTime.now(),
      pinned: existing?.pinned ?? false,
      archived: existing?.archived ?? false,
    );
    notifyListeners();
  }

  /// 会话索引帧 → 行缓存 + 统一事件（快照整体 / 增量**全部**应用）。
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
      return;
    }
    for (final d in frame.deltas) {
      if (d.upserted != null) {
        _upsertSessionRow(d.upserted!);
      } else if (d.removedId != null && d.removedId!.isNotEmpty) {
        _sessionRows.remove(d.removedId);
        notifyListeners();
      }
    }
  }

  void _upsertSessionRow(V4SessionEntry e) {
    final existing = _sessionRows[e.sessionId];
    final title = e.title.trim();
    _sessionRows[e.sessionId] = ZcodeSessionRow(
      sessionId: e.sessionId,
      title: title.isNotEmpty
          ? title
          : (existing?.title ?? '(未命名会话)'),
      phase: e.phase.isNotEmpty ? e.phase : existing?.phase ?? 'unknown',
      lastPreview: e.lastAssistantPreview ?? existing?.lastPreview,
      lastActivityAt: e.lastActivityAt ?? existing?.lastActivityAt ?? DateTime.now(),
      pinned: existing?.pinned ?? false,
      archived: existing?.archived ?? false,
    );
    _eventsController.add(SessionStateEvent(e.sessionId,
        status: _phaseStatus(e.phase),
        title: title,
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
  Future<List<AgentSessionSummary>> listSessions() async {
    final rows = _sessionRows.values.toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.lastActivityAt.compareTo(a.lastActivityAt);
      });
    // 复测 #15 项 1a：归档会话**保留在列表里**（带 archived 标记），由 UI
    // 侧「显示归档」开关决定可见性——旧的硬过滤 = 「归档会话手机上永远
    // 找不回」，正是「会话没全同步」观感的来源之一。
    return [
      for (final r in rows)
        AgentSessionSummary(
          platform: platform,
          sessionId: r.sessionId,
          title: r.title,
          subtitle: r.lastPreview,
          status: _phaseStatus(r.phase),
          lastActiveAt: r.lastActivityAt,
          running: r.phase == 'running' ||
              r.phase == 'prewarming' ||
              r.phase == 'busy',
          archived: r.archived,
        ),
    ];
  }

  /// 订阅会话帧（`subscribeConversationV4([{...scope, sessionId}])`）。
  /// 桥未就绪时只登记待订阅主题，`_resubscribeConversations` 在桥就绪后补订。
  @override
  Future<void> openSession(String sessionId) async {
    final state = _v4Sessions[sessionId] ?? _makeSessionState(sessionId);
    state.pendingSubscriptionTopic = 'conversation/$sessionId';
    final ch = _channel;
    if (ch == null || _activeWorkspaceKey == null) {
      _logLine('openSession($sessionId)：桥未就绪，待桥就绪后补订');
      return;
    }
    if (state.subscriptionId != null) return; // 已订阅（重订阅由 _resetBridge 清空）
    try {
      final ack = await ch.call(
          ZChannel.zcodeAgent,
          V4Const.cSubscribeConversation,
          [
            {..._sessionsIndexScope, 'sessionId': sessionId}
          ], timeout: const Duration(seconds: 60));
      final ackMap = ack is Map ? ack : const {};
      state.subscriptionId =
          (ackMap['ack'] as Map?)?['subscriptionId']?.toString();
      state.logEpoch =
          (ackMap['ack'] as Map?)?['logEpoch']?.toString();
      _logLine('subscribe $sessionId → ${state.subscriptionId}');
      if (state.subscriptionId == null) {
        throw StateError('订阅应答缺 subscriptionId');
      }
      // ack 之前到达的帧回放
      final staged = _stagedConvFrames.remove(sessionId) ?? const [];
      var replayed = 0;
      for (final inner in staged) {
        if (inner['subscriptionId'] != state.subscriptionId) continue;
        state.applyTopicFrame(V4TopicFrame(inner));
        replayed++;
      }
      if (staged.isNotEmpty) _logLine('回放 $replayed/${staged.length} 帧暂存会话帧');
      _syncSessionRow(state);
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
            ], timeout: const Duration(seconds: 10));
      } catch (_) {}
    }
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
  /// envelope 内**不带** workspace（宿主 `gn(K,E(K))` 用 scope 现算注入）；
  /// clientId 必须与 initialize 的一致（宿主 `fault.command.clientMismatch`）。
  /// 返回完整 ack（result 里可能带新会话 id 等，见 [createSessionWithText]）。
  Future<V4CommandAck> _command(String? sessionId, String type,
      Map<String, dynamic> payload) async {
    final ch = _channel;
    if (ch == null) throw StateError('工作区桥未就绪');
    final state = sessionId == null ? null : _v4Sessions[sessionId];
    final sender = V4CasSender(
      send: (envelope) async {
        final result = await ch.call(
            ZChannel.zcodeAgent,
            V4Const.cSendCommand,
            [
              {..._sessionsIndexScope, 'envelope': envelope}
            ], timeout: const Duration(seconds: 30));
        return V4CommandAck(result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{});
      },
      currentRevision: state?.revision ?? 0,
    );
    final ack = await sender.run(
        commandId: _newCommandId(),
        clientId: _ensureClientId(),
        sessionId: sessionId,
        type: type,
        payload: payload);
    if (!ack.ok) {
      throw V4RpcError('命令 $type 失败：${ack.status} ${ack.message ?? ''}');
    }
    return ack;
  }

  /// 新建会话并发送第一条消息，返回**新会话 id**（§9.4 命令结果 union：
  /// `{type:"createSession", sessionId}` —— 复测 #0：App 端新建对话后
  /// 立即打开它，不再停在「空对话无输入框」的界面）。
  ///
  /// [attachments] 复测 #15 项 1b：附件随首条消息发送。协议顺序 = create
  /// （不带 firstInput，附件需要已存在的 sessionId）→ 三段式上传 →
  /// sendText(text+refs)——UI 语义仍是「一条消息带附件」，只是协议上
  /// 拆成原子序列。
  Future<String?> createSessionWithText(String text,
      {List<PendingAttachment>? attachments}) async {
    final key = _activeWorkspaceKey;
    if (key == null) throw StateError('工作区桥未就绪');
    final hasFiles = attachments != null && attachments.isNotEmpty;
    final ack = await _command(
        null,
        V4Commands.createSession,
        // 附件-only 或空正文：不带 firstInput（避免桌面出现空用户消息行）
        V4Commands.createSessionPayload(
            workspaceId: key, text: (hasFiles || text.isEmpty) ? null : text));
    String? sid;
    final result = ack.raw['result'];
    if (result is Map) {
      sid = (result['sessionId'] ?? result['result']?['sessionId'])?.toString();
    }
    sid ??= ack.raw['sessionId']?.toString();
    if (sid == null || sid.isEmpty) {
      // 服务端没回 sessionId：靠列表刷新兜底（新会话稍后会出现在任务列表）
      unawaited(_refreshTaskList());
      return null;
    }
    if (hasFiles) {
      final refs = <Map<String, dynamic>>[
        for (final a in attachments) await uploadAttachment(sid, a)
      ];
      await _command(sid, V4Commands.sendText,
          V4Commands.sendTextPayload(text, attachments: refs));
    }
    _logLine('createSession → $sid');
    await openSession(sid);
    return sid;
  }

  /// 发送一个已构造好的 sendText envelope（附件 + 引用等组合场景用）。
  Future<void> sendRawText(String sessionId, Map<String, dynamic> payload) =>
      _command(sessionId, V4Commands.sendText, payload);

  @override
  Future<void> sendMessage(String sessionId, String text,
      {List<PendingAttachment>? attachments}) async {
    if (_activeWorkspaceKey == null) throw StateError('工作区桥未就绪');
    // 无会话 → createSession（sessionId 必须为 null，宿主 schema `sessionId: nullable`）
    if (sessionId.isEmpty) {
      // 附件需要已存在的 sessionId（begin/chunk 入参带 sessionId）——
      // 复用 createSessionWithText 的 create→upload→sendText 原子序列
      await createSessionWithText(text, attachments: attachments);
      return;
    }
    final refs = await _uploadAll(sessionId, attachments);
    await _command(sessionId, V4Commands.sendText,
        V4Commands.sendTextPayload(text, attachments: refs));
  }

  /// 待上传附件 → 三段式上传 → cc 引用列表（任一失败抛错，调用方提示）。
  Future<List<Map<String, dynamic>>> _uploadAll(
      String sessionId, List<PendingAttachment>? attachments) async {
    if (attachments == null || attachments.isEmpty) return const [];
    final out = <Map<String, dynamic>>[];
    for (final a in attachments) {
      out.add(await uploadAttachment(sessionId, a));
    }
    return out;
  }

  /// 附件三段式上传（复测 #15 项 1b；§14：begin→chunk 384KB→commit→ref）。
  ///
  /// ZCode 通道面只收字节——调用方先把文件读进内存（`PendingAttachment.bytes`）。
  Future<Map<String, dynamic>> uploadAttachment(
      String sessionId, PendingAttachment attachment) async {
    final ch = _channel;
    if (ch == null) throw StateError('工作区桥未就绪');
    final bytes = attachment.bytes;
    if (bytes == null) {
      throw StateError('附件缺原始字节（ZCode 需先读入内存再上传）');
    }
    if (bytes.length > V4Attachment.maxBytes) {
      throw StateError('附件超过桌面端 20MB 上限');
    }
    final uploadId = 'up-${_newId('f', 8).split('-').last}';
    final name = attachment.name ?? attachment.path.split(RegExp(r'[\\/]')).last;
    final mime = attachment.mime ?? 'application/octet-stream';
    final checksum = 'sha256:${sha256.convert(bytes).toString()}';
    final scope = _sessionsIndexScope;
    final begin = await ch.call(ZChannel.zcodeAgent, V4Const.cAttachmentBegin, [
      V4Commands.attachmentBegin(
          scope: scope,
          sessionId: sessionId,
          uploadId: uploadId,
          fileName: name,
          mime: mime,
          totalBytes: bytes.length,
          checksum: checksum)
    ], timeout: const Duration(seconds: 30));
    // begin 返回 {uploadId,state:"staging"|"committed",nextChunkIndex,ref?}：
    // committed = checksum 命中秒传（断点/重复上传），无需再传 chunk。
    final bMap = begin is Map ? begin : const {};
    if (bMap['state']?.toString() != 'committed') {
      var next = (bMap['nextChunkIndex'] is num)
          ? (bMap['nextChunkIndex'] as num).toInt()
          : 0;
      final chunks = V4Attachment.chunksFor(bytes.length);
      if (chunks > V4Attachment.maxChunks) {
        throw StateError('附件分片数超桌面端上限（64）');
      }
      for (var i = next; i < chunks; i++) {
        final start = i * V4Attachment.chunkBytes;
        final end = min(start + V4Attachment.chunkBytes, bytes.length);
        final r = await ch.call(
            ZChannel.zcodeAgent,
            V4Const.cAttachmentChunk,
            [
              V4Commands.attachmentChunk(
                  scope: scope,
                  sessionId: sessionId,
                  uploadId: uploadId,
                  chunkIndex: i,
                  dataBase64: base64Encode(bytes.sublist(start, end)))
            ],
            timeout: const Duration(seconds: 60));
        final expect = (r is Map ? r['nextChunkIndex'] : null);
        if (expect is! num || expect.toInt() != i + 1) {
          throw StateError('附件上传进度异常（chunk $i → next=$expect）');
        }
        next = expect.toInt();
      }
    }
    final commit = await ch.call(
        ZChannel.zcodeAgent,
        V4Const.cAttachmentCommit,
        [V4Commands.attachmentFinish(scope: scope, sessionId: sessionId, uploadId: uploadId)],
        timeout: const Duration(seconds: 30));
    final ref = commit is Map ? commit['ref']?.toString() : null;
    if (ref == null || ref.isEmpty) {
      throw StateError('附件 commit 未返回 ref');
    }
    _logLine('attachment ok：$name（${bytes.length}B）→ ref=$ref');
    return V4Commands.attachmentRef(
        ref: ref, fileName: name, mime: mime, bytes: bytes.length);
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
  ///
  /// 复测 #12：thought 先按会话 config.thoughtLevels 校正——手输目录/旧
  /// 回显给出的档位若不在桌面声明列表里，switchModelConfig 会被桌面直接
  /// 拒绝（表现为「思考强度切不动」）；有声明列表时夹到合法档位。
  @override
  Future<void> switchModel(String sessionId,
      {String? provider, String? model, String? thought}) async {
    final cfg = _v4Sessions[sessionId]?.config;
    final p = provider ?? cfg?['provider']?.toString() ?? '';
    final m = model ?? cfg?['model']?.toString() ?? '';
    var t = thought ?? cfg?['thought']?.toString() ?? 'off';
    final levels = (cfg?['thoughtLevels'] as List?)
        ?.map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();
    if (levels != null && levels.isNotEmpty && !levels.contains(t)) {
      t = levels.contains('off') ? 'off' : levels.first;
    }
    await _command(sessionId, V4Commands.switchModelConfig,
        V4Commands.switchModelConfigPayload(provider: p, model: m, thought: t));
  }

  /// 当前会话 config（模型切换 UI 数据源：provider/model/thought/thoughtLevels）。
  Map<String, dynamic>? sessionConfig(String sessionId) =>
      _v4Sessions[sessionId]?.config;

  // ---- 复测 #0 功能补齐（命令面 + 服务通道面） ----

  /// 切换协作模式（§9.3：mode = build|edit|plan|yolo|guarded）。
  Future<void> switchMode(String sessionId, String mode) =>
      _command(sessionId, V4Commands.switchCollaborationMode,
          V4Commands.switchCollaborationModePayload(mode));

  /// 跟随模式（queue=排队 | guide=引导追问）。
  Future<void> setFollowupMode(String sessionId, String mode) =>
      _command(sessionId, V4Commands.setFollowupMode,
          V4Commands.setFollowupModePayload(mode));

  /// 压缩上下文（桌面「压缩对话」同款）。
  Future<void> compactContext(String sessionId) =>
      _command(sessionId, V4Commands.compact, const {});

  /// 删除会话（桌面端同步消失；本端行缓存清掉）。
  Future<void> deleteSession(String sessionId) async {
    await _command(sessionId, V4Commands.deleteSession, const {});
    _sessionRows.remove(sessionId);
    final st = _v4Sessions.remove(sessionId);
    st?.subscriptionId = null;
    notifyListeners();
  }

  /// #18 项 5：编辑用户消息后重发（V4 editUserQuery——桌面回退到该消息
  /// 之前并按新文本重跑；ack disposition = rewind|fork|blocked）。
  /// 行级 flags（canEdit）由 UI 预判；这里只透传桌面拒绝原因。
  Future<void> editUserQuery(String sessionId, int rowId, String entityId,
      String newText) async {
    final t = newText.trim();
    if (t.isEmpty) throw StateError('编辑后的消息不能为空');
    await _command(sessionId, V4Commands.editUserQuery,
        V4Commands.editUserQueryPayload(rowId, entityId, t));
  }

  /// #18 项 5：对某个回合重新回复（V4 retryTurn——桌面回退到该回合之前
  /// 重新生成；通常只对最后一条回复可用，桌面会给 reasonCode）。
  Future<void> retryTurn(String sessionId, int rowId, String entityId) async {
    await _command(sessionId, V4Commands.retryTurn,
        V4Commands.retryTurnPayload(rowId, entityId));
  }

  /// 重命名会话（V4Commands.renameSession；本端行缓存同步改标题并广播
  /// SessionStateEvent，驱动首页/侧边栏立即刷新）。
  Future<void> renameSession(String sessionId, String title) async {
    final t = title.trim();
    if (t.isEmpty) return;
    await _command(sessionId, V4Commands.renameSession,
        V4Commands.renameSessionPayload(t));
    final row = _sessionRows[sessionId];
    if (row != null) {
      _sessionRows[sessionId] = ZcodeSessionRow(
        sessionId: row.sessionId,
        title: t,
        phase: row.phase,
        lastActivityAt: row.lastActivityAt,
        lastPreview: row.lastPreview,
        pinned: row.pinned,
        archived: row.archived,
      );
      _eventsController.add(SessionStateEvent(sessionId,
          status: _phaseStatus(row.phase),
          title: t,
          lastActiveAt: row.lastActivityAt));
    }
    notifyListeners();
  }

  /// 发送消息并携带引用上下文（添加上下文的可落地路径：引用已有个消息文本，
  /// §9.3 conversationQuotes：单条 ≤8000 字、总 ≤16000 字）。
  Future<void> sendMessageWithQuotes(
      String sessionId, String text,
      List<({String text, String? senderName, DateTime? sentAt})> quotes) async {
    if (_activeWorkspaceKey == null) throw StateError('工作区桥未就绪');
    if (sessionId.isEmpty) {
      // 新会话 + 引用：firstInput 无 conversationQuotes 字段 → 引用折进文本
      final quoted = quotes.isEmpty
          ? text
          : '${quotes.map((q) => q.text).join('\n---\n')}\n---\n$text';
      await _command(null, V4Commands.createSession,
          V4Commands.createSessionPayload(workspaceId: _activeWorkspaceKey!, text: quoted));
      return;
    }
    await _command(sessionId, V4Commands.sendText,
        V4Commands.sendTextPayloadWithQuotes(text, quotes));
  }

  /// 服务通道 RPC（channel.service 面按方法名分发；失败返回 null 不抛）。
  static const _svcTimeout = Duration(seconds: 12);

  /// 复测 #11：带错误透传的调用 —— 返回 (结果, 错误文案)。桌面端抛错时
  /// UI 显示**真实错误**（如 no_active_workspace）而不是笼统的「未响应」。
  Future<(Object?, String?)> _serviceCallE(String channel, String method,
      [List<Object?> args = const [],
      Duration timeout = _svcTimeout]) async {
    final ch = _channel;
    if (ch == null) return (null, '通道未建立（桌面桥未就绪）');
    try {
      return (await ch.call(channel, method, args, timeout: timeout), null);
    } catch (e) {
      _logLine('$channel.$method 失败：$e');
      return (null, '$e');
    }
  }

  Future<Object?> _serviceCall(String channel, String method,
      [List<Object?> args = const []]) async {
    final (r, _) = await _serviceCallE(channel, method, args);
    return r;
  }

  /// 使用统计（复测 #11 根因修复）：**zcode-agent 通道 getAppUsageStats**。
  ///
  /// 旧实现走 usage-stats 通道 getSnapshot —— 那是桌面 UI 的 BigModel 外部
  /// API 统计（需要桌面 bigmodel API key，否则抛 no_bigmodel_api_key），
  /// 不是移动终端面。终端面真身在 zcode-agent 大对象上（bundle 4.2.1
  /// host index.js `getAppUsageStats(w)`）：`{range, timeZone}` → 运行时
  /// `v4/usage/stats`，返回 `{range,generatedAt,timeZone,source:'agent-db',
  /// summary,heatmap,dailyModelUsage,models,tools}`（zod schema eB 逐字）。
  Future<(Map<String, dynamic>?, String?)> usageStatsE({String range = '7d'}) async {
    final off = DateTime.now().timeZoneOffset.inMinutes;
    final sign = off < 0 ? '-' : '+';
    final abs = off.abs();
    final tzStr = '$sign${(abs ~/ 60).toString().padLeft(2, '0')}:'
        '${(abs % 60).toString().padLeft(2, '0')}';
    final (r, err) = await _serviceCallE(ZChannel.zcodeAgent, 'getAppUsageStats', [
      {'range': range, 'timeZone': tzStr}
    ]);
    if (err != null) {
      // 桌面语义化错误转可读文案（bundle getUsageStatsSnapshot 的抛错点）
      if (err.contains('no_active_workspace')) {
        return (null, '当前工作区没有活动运行时——先打开一个会话再刷新');
      }
      return (null, err);
    }
    return (r is Map ? Map<String, dynamic>.from(r) : null,
        r == null ? '桌面端返回了空统计' : null);
  }

  Future<Map<String, dynamic>?> usageStats({String range = '7d'}) async {
    final (r, _) = await usageStatsE(range: range);
    return r;
  }

  /// 额度快照（usage-stats.getEntitlementSnapshot）。
  ///
  /// 复测 #15 项 4 取证结论（桌面 4.2.1 bundle）：这条通道**就是桌面额度
  /// 真身所在层**——`usage-stats` 与 `coding-plan-subscription` 都在移动桥
  /// 白名单 D7e 内；终端面（zcode-agent 大对象）全部 ~110 个方法逐一枚举
  /// **没有任何额度/套餐方法**。返回形状（getSnapshotForRequest 逐字）：
  /// ```
  /// {generatedAt, authenticated:true,
  ///  unavailableReason?: "no_plan"|"unavailable"|"not_configured",
  ///  remaining?: {count,isShow,percentage,nextResetTime}|null,
  ///  subscription, quota:{level,limits}|null, mcpQuota}
  /// ```
  /// 「额度不可用」的来源 = 桌面账号层如实上报（桌面未登录编码套餐/未配置
  /// BigModel Key 时 unavailableReason=not_configured / no_plan），不是接错
  /// 层——桌面端同状态下同样显示为空。修复 = 错误透传 + 原因精确转译 +
  /// 空态说明（UI 侧），不再把 RPC 失败与「桌面说没有」混为同一个文案。
  Future<(Map<String, dynamic>?, String?)> usageEntitlementE() async {
    final (r, err) = await _serviceCallE(
        ZChannel.usageStats, 'getEntitlementSnapshot', [const {}]);
    if (err != null) return (null, err);
    return (r is Map ? Map<String, dynamic>.from(r) : null,
        r == null ? '桌面端返回了空额度快照' : null);
  }

  Future<Map<String, dynamic>?> usageEntitlement() async {
    final (r, _) = await usageEntitlementE();
    return r;
  }

  /// 模型目录（model-selection.getView）：providers[].models[]（过滤 hidden）。
  Future<List<({String providerId, String providerName, String modelId})>?>
      modelCatalog() async {
    final r = await _serviceCall(ZChannel.modelSelection, 'getView');
    if (r is! Map) return null;
    final providers = r['providers'];
    if (providers is! List) return null;
    final out = <({String providerId, String providerName, String modelId})>[];
    for (final p in providers) {
      if (p is! Map) continue;
      final pid = p['providerId']?.toString() ?? '';
      final pname = p['providerName']?.toString() ?? pid;
      final models = p['models'];
      if (models is! List) continue;
      for (final m in models) {
        if (m is! Map) continue;
        final cfg = m['config'];
        if (cfg is Map && cfg['visibility']?.toString() == 'hidden') continue;
        final mid = m['modelId']?.toString() ?? '';
        if (mid.isNotEmpty) out.add((providerId: pid, providerName: pname, modelId: mid));
      }
    }
    return out;
  }

  /// 定时任务（复测 #11 根因修复）：**zcode-agent 通道终端面方法**。
  ///
  /// 旧实现往 zcode-task 通道发 automationList / automation/list / list ——
  /// 三个名字都不是 zcodeTaskService 的方法（它只有 listTasks/getTaskMeta/
  /// goalSession 系列），必然 method-not-found。真身（bundle 4.2.1 host
  /// index.js 工作区宿主大对象，与 helloConversationV4 同一服务）：
  /// `listAutomations / createAutomation / updateAutomation /
  /// deleteAutomation / setAutomationEnabled / restartAutomation /
  /// runAutomationNow / listAutomationRuns / deleteAutomationRun`。
  /// 列表项形状 = toProtocolAutomation：automationId/title/cronExpr/prompt/
  /// modelSelection/mode/targetTaskId/enabled/lifecycleStatus/nextRunAt/
  /// lastRunAt/runCount/recurring/maxRuns/scheduleRule。
  Future<(List<Map<String, dynamic>>?, String?)> listAutomationsE() async {
    final (r, err) = await _serviceCallE(ZChannel.zcodeAgent, 'listAutomations', [
      _sessionsIndexScope
    ], const Duration(seconds: 10));
    if (err != null) {
      if (err.contains('no_active_workspace')) {
        return (null, '当前工作区没有活动运行时——先打开一个会话再刷新');
      }
      return (null, err);
    }
    List raw;
    if (r is List) {
      raw = r; // 终端面 listAutomations 直接返回数组（o.list(w)）
    } else if (r is Map && r['automations'] is List) {
      raw = r['automations'] as List; // 兜底：桌面若按 {automations:[…]} 包一层
    } else {
      return (null, r == null ? '桌面端返回了空列表' : '返回形状不认识');
    }
    final out = <Map<String, dynamic>>[];
    for (final a in raw) {
      if (a is! Map) continue;
      final m = Map<String, dynamic>.from(a);
      // 内部对象可能没有 lifecycleStatus —— 用 enabled 归一出 UI 需要的状态
      if (!m.containsKey('lifecycleStatus') && m['enabled'] is bool) {
        m['lifecycleStatus'] = m['enabled'] == true ? 'active' : 'paused';
      }
      out.add(m);
    }
    return (out, null);
  }

  Future<List<Map<String, dynamic>>?> listAutomations() async {
    final (r, _) = await listAutomationsE();
    return r;
  }

  /// 新建定时任务（终端面 createAutomation：cronExpr / relativeDelayMinutes /
  /// scheduleRule 三选一；**没有** intervalUnit/interval —— 那是网关→运行时
  /// 内部面的字段）。
  Future<String?> createAutomation({
    required String prompt,
    String? title,
    String? cronExpr,
    int? relativeDelayMinutes,
    bool recurring = true,
    int? maxRuns,
  }) async {
    final payload = {
      ..._sessionsIndexScope,
      'prompt': prompt,
      if (title != null && title.isNotEmpty) 'title': title,
      if (cronExpr != null && cronExpr.isNotEmpty) 'cronExpr': cronExpr,
      if (relativeDelayMinutes != null) 'relativeDelayMinutes': relativeDelayMinutes,
      'recurring': recurring,
      if (maxRuns != null) 'maxRuns': maxRuns,
    };
    final (r, err) = await _serviceCallE(ZChannel.zcodeAgent, 'createAutomation',
        [payload], const Duration(seconds: 12));
    if (err != null) return null;
    if (r is Map) {
      final a = r['automation'] is Map ? r['automation'] : r;
      return a['automationId']?.toString();
    }
    return null;
  }

  /// 暂停/恢复定时任务（终端面 setAutomationEnabled{automationId,enabled}）。
  Future<bool> pauseAutomation(String automationId, {bool pause = true}) async {
    final (_, err) = await _serviceCallE(
        ZChannel.zcodeAgent,
        'setAutomationEnabled',
        [
          {..._sessionsIndexScope, 'automationId': automationId, 'enabled': !pause}
        ],
        const Duration(seconds: 10));
    return err == null;
  }

  /// 删除定时任务（终端面 deleteAutomation{automationId}）。
  Future<bool> deleteAutomation(String automationId) async {
    final (_, err) = await _serviceCallE(
        ZChannel.zcodeAgent,
        'deleteAutomation',
        [
          {..._sessionsIndexScope, 'automationId': automationId}
        ],
        const Duration(seconds: 10));
    return err == null;
  }

  /// 定时任务运行历史（终端面 listAutomationRuns{automationId} —— 4.2.1
  /// 已在移动桥暴露，此前 doc 15 记录的「阻塞」是取证面看错层）。
  Future<List<Map<String, dynamic>>> listAutomationRuns(String automationId) async {
    final (r, err) = await _serviceCallE(
        ZChannel.zcodeAgent,
        'listAutomationRuns',
        [
          {..._sessionsIndexScope, 'automationId': automationId}
        ],
        const Duration(seconds: 10));
    if (err != null || r == null) return const [];
    final raw = r is Map ? (r['runs'] ?? r['items']) : r;
    if (raw is! List) return const [];
    return [for (final x in raw) if (x is Map) Map<String, dynamic>.from(x)];
  }

  // ---- 闲时任务（复测 #11 根因修复）----
  //
  // bundle 4.2.1 实证：① `off-peak-task` 通道不在工作区宿主的服务集合里
  // （remote workspace RPC v1 契约 I$ 无 offPeakTaskService）→ 终端调用
  // `off-peak-task.list/createTask` 必然 "Service not registered"——这就是
  // 「通道不可用」的根因；② 终端面上闲时的全部暴露 = zcode-agent 大对象的
  // `onDynamicOffPeakLifecycle`（事件）+ `controlOffPeakExecutionV4`（运行中
  // 执行的取消/换票，需要 sessionId+executionId，来自生命周期事件）；
  // ③ 列表/创建在桌面属于窗口侧服务，移动桥不可达。
  // 策略：订阅生命周期事件积累任务视图（toProtocolOffPeakTaskSnapshot 形状：
  // offPeakTaskId/title/status/queuePosition/sessionId/createdAt），无事件时
  // UI 明示「列表不暴露」，创建卡换成引导文案。

  /// 生命周期事件积累的闲时任务（offPeakTaskId → 视图）。
  final Map<String, Map<String, dynamic>> _offPeakTasks = {};
  void Function()? _offPeakListenCancel;

  /// 闲时任务当前视图（createdAt 倒序，上限 20 —— 对齐桌面 offPeakList）。
  List<Map<String, dynamic>> get offPeakTasks {
    final list = _offPeakTasks.values.toList()
      ..sort((a, b) {
        final ca = a['createdAt'];
        final cb = b['createdAt'];
        final ta = ca is num ? ca.toInt() : 0;
        final tb = cb is num ? cb.toInt() : 0;
        return tb.compareTo(ta);
      });
    return list.take(20).toList();
  }

  void _onOffPeakLifecycle(Object? event) {
    if (event is! Map) return;
    // 载荷形状防御式解析：快照映射 = NQ{offPeakTaskId,title,status,
    // queuePosition?,sessionId?,createdAt}（bundle 实证），事件通知还可能
    // 带 executionId/phase 等扩展字段；id 兜底取 executionId（运行中执行
    // 事件可能只有它——没有就永远积累不出视图，等于「闲时没功能」）。
    void upsert(Map raw) {
      final t = Map<String, dynamic>.from(raw);
      final id = (t['offPeakTaskId'] ?? t['executionId'] ?? t['id'])
              ?.toString() ??
          '';
      if (id.isEmpty) return;
      final prev = _offPeakTasks[id];
      // 快照缺 createdAt 时保留旧值（事件流增量可能只带状态翻转）
      if (!t.containsKey('createdAt') && prev?['createdAt'] != null) {
        t['createdAt'] = prev!['createdAt'];
      }
      _offPeakTasks[id] = t;
    }

    final task = event['task'];
    if (task is Map) {
      upsert(task);
    } else if (event['offPeakTaskId'] != null ||
        event['executionId'] != null) {
      upsert(event);
    }
    final snapshot = event['snapshot'];
    if (snapshot is List) {
      for (final t in snapshot) {
        if (t is Map) upsert(t);
      }
    }
    notifyListeners();
  }

  /// 闲时任务列表：生命周期积累视图。**不再**向 off-peak-task 通道发
  /// 必然失败的调用；空列表由 UI 区分「没有任务」与「列表不暴露」。
  List<Map<String, dynamic>> listOffPeakTasks() => offPeakTasks;

  /// 复测 #12 —— 运行中闲时执行的控制（终端面唯一可做的闲时操作）：
  /// `zcode-agent.controlOffPeakExecutionV4(w)`，桌面实现
  /// `P1.parse(w.control)` → 运行时 `v4/conversation/offPeakControl`。
  /// 可做动作：cancel（取消当前执行）；replace_ticket 桌面内部使用不暴露。
  /// 返回 (结果, 错误文案)。
  Future<(Object?, String?)> controlOffPeakExecution({
    required String sessionId,
    required String executionId,
    String action = 'cancel',
  }) {
    return _serviceCallE(
        ZChannel.zcodeAgent,
        'controlOffPeakExecutionV4',
        [
          {
            ..._sessionsIndexScope,
            'sessionId': sessionId,
            'executionId': executionId,
            'control': {
              'sessionId': sessionId,
              'executionId': executionId,
              'action': action,
            },
          }
        ],
        const Duration(seconds: 12));
  }

  /// 新建闲时任务：4.2.1 移动桥**未暴露**创建（终端面无 offPeak/create，
  /// 桌面窗口侧服务不可达）。返回精确阻塞文案，引导走桌面端或让 agent 建。
  Future<(String?, String?)> createOffPeakTask({
    required String title,
    required String prompt,
    String? permissionMode,
    String? model,
    String? thoughtLevel,
  }) async {
    return (
      null,
      '桌面端未向移动桥暴露闲时任务创建（4.2.1 终端面无 offPeak/create）——'
          '请在桌面端创建，或直接在对话里让 agent 用闲时工具建'
    );
  }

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
    await _connectRelay(sid, mid: await vault.readSecret(ns, 'mid'));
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
    _taskIds.clear();
    _v4Sessions.clear();
    _jwt = null;
    _linkGen++; // 作废在途引导流程
    _terminalClientSessionId = '';
    _phase('idle');
    _setStatus(const AdapterStatus(
        auth: AuthState.unauthenticated, link: LinkState.disconnected));
  }

  List<String> debugLog() => List.unmodifiable(_logLines);

  @override
  Future<void> dispose() async {
    _disposed = true;
    _linkGen++;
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
    this.pinned = false,
    this.archived = false,
  });
  final String sessionId;
  final String title;
  final String phase;
  final String? lastPreview;
  final DateTime lastActivityAt;
  final bool pinned;

  /// 归档任务不出现在会话列表（`zcode-task.listArchivedTasks`）。
  final bool archived;
}

/// 协议链路步骤状态。
enum ZcodeLinkState { pending, ok, failed }

/// 引导链一步的诊断记录（ZCode Shell 诊断面板逐行展示）。
class ZcodeLinkStep {
  const ZcodeLinkStep(this.name, this.state, this.detail, this.at);

  /// relay / bootstrap / bridge / handshake / tasks / sessions-index。
  final String name;
  final ZcodeLinkState state;
  final String detail;
  final DateTime at;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
