/// ZCode V2 云 relay 客户端 —— 帧协议以官方 Relay V2 契约
/// （zai-org/ZCode docs/web-remote-control/relay-v2-pairing.md）+ 本地桌面版
/// app.asar 反编译 schema 为准（docs/phase0/03 §2），终端侧行为对齐社区
/// zcode_remote 的 RelayClient 状态机。
///
/// 帧为扁平 JSON（契约字段集，多一字段都可能被 strict 校验拒收）：
/// 出站 `auth_init{device_sid, meta?, client_ts?}` /
///      `pair_status_query{client_ts}`（**不带 device_sid**） /
///      `data{payload, client_ts}`（client_ts 一律**秒级** Unix 时间戳）
/// 入站 `auth_ack{device_sid, terminal_sid?, pair_status: waiting|matched, server_ts?}` /
///      `pair_status_ack{terminal_sid?, pair_status, server_ts?}` /
///      `data{payload, server_ts?}` /
///      `error{code: AUTH_FAILED|WRONG_PARAM|KICKED|INTERNAL|DEVICE_OFFLINE, message?, server_ts?}`
///
/// WS 入口 `wss://<api>/api/v1/remote/ws2?token=…&mid=…`：token 是一次性
/// role=terminal token，**每次建连前重新申请**（[ZcodeRelayV2Client.connect]
/// 每轮先走 [TerminalTokenProvider]），URL 从不复用；`mid` 为配对设备 id。
///
/// 重连契约（复测 #16 逐项对齐）：
/// - 心跳 5s ±1s jitter；独立 15s ACK watchdog 判失联（无任何入站帧即断）；
/// - KICKED：首次延迟 2~5s 随机、换新 token 重连**一次**；60s 内再次收到
///   → 停止自动重连，transport 置 kicked（回前台 [resumeIfNeeded] 或手动重连恢复）；
/// - token 接口 401 → auth-required，停止自动重连（不清除已启用记录）；
/// - 5xx/网络错误：1s 起、上限 30s、带 jitter 指数退避，auth_ack 后清零。
///
/// HTTP（asar `ms()` 客户端）：POST /api/v1/remote/token {role:"terminal"}
/// `Authorization: Bearer <z.ai JWT>`，15s 超时；响应 `{code:0,msg,data:{token(22字符),expires_in}}`。
/// 【实测 2026-12-19】无 JWT → HTTP 401：terminal 侧需要 z.ai OAuth 登录（人工步骤）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'pair_url.dart';

/// 一次性 terminal token 获取器（JWT 注入点 —— OAuth 人工步骤完成后由 app 层提供）。
abstract class TerminalTokenProvider {
  /// POST {apiOrigin}/api/v1/remote/token `{role:"terminal"}`，Bearer JWT。
  Future<String> fetchToken(String apiOrigin);
}

/// 静态 JWT 提供器（用户登录后的 JWT 直注；测试/人工流程用）。
class StaticJwtTokenProvider implements TerminalTokenProvider {
  StaticJwtTokenProvider(this._jwt);

  final String _jwt;

  @override
  Future<String> fetchToken(String apiOrigin) async {
    final client = HttpClient();
    try {
      final req = await client
          .postUrl(Uri.parse('$apiOrigin/api/v1/remote/token'))
          .timeout(const Duration(seconds: 15));
      req.headers.set('Authorization', 'Bearer $_jwt');
      req.headers.set('Content-Type', 'application/json');
      req.add(utf8.encode('{"role":"terminal"}'));
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401) {
        throw RelayAuthRequired('terminal token 需 z.ai JWT（401，实测确认）');
      }
      if (res.statusCode >= 500) throw RelayUnavailable('relay 5xx: ${res.statusCode}');
      final j = jsonDecode(body) as Map<String, dynamic>;
      if (j['code'] != 0) throw RelayUnavailable('token code=${j['code']} ${j['msg']}');
      final token = (j['data'] as Map<String, dynamic>)['token'] as String;
      if (!RegExp(ZcodeRelayV2.tokenPattern).hasMatch(token)) {
        throw RelayProtocolError('token 形状不符 22 字符 Base64URL 规范');
      }
      return token;
    } finally {
      client.close(force: true);
    }
  }
}

/// 可注入 socket 抽象（测试假件用）。
abstract class RelaySocket {
  Stream<Object?> get stream;
  void add(Object data);
  Future<void> close();
}

/// relay socket 的关闭码视图（可选能力；测试假件无需实现）。
///
/// 关闭码语义（官方 web 终端 `relayCloseReason`）：
/// 4004 session-not-found / 4009 session-conflict / 4010 desktop-disconnected /
/// 4011 session-expired / 4012 workspace-closed / 4013 invalid-mobile-connection。
abstract class RelaySocketCloseInfo {
  int? get closeCode;
  String? get closeReason;
}

class _IoRelaySocket implements RelaySocket, RelaySocketCloseInfo {
  _IoRelaySocket(this._ws);
  final WebSocket _ws;

  @override
  int? get closeCode => _ws.closeCode;

  @override
  String? get closeReason => _ws.closeReason;

  @override
  Stream<Object?> get stream => _ws;

  @override
  void add(Object data) => _ws.add(data);

  @override
  Future<void> close() => _ws.close();
}

/// relay 入站帧。
class RelayFrame {
  const RelayFrame(this.type, this.raw);
  final String type;
  final Map<String, dynamic> raw;

  String? get errorCode => raw['code'] as String?;
  String? get pairStatus => raw['pair_status'] as String?;
  Map<String, dynamic>? get payload => raw['payload'] is Map<String, dynamic>
      ? raw['payload'] as Map<String, dynamic>
      : null;
}

/// 失败分类（[ZcodeRelayV2Client.lastFailure]）。
class RelayFailure {
  const RelayFailure(this.reason, [this.message]);
  final String reason;
  final String? message;

  /// 严重失败类：凭据失效 / 桌面端不在线 / 等待配对超时。配对成功之后
  /// 这类失败也会按 30s 周期慢速自愈（复测 #14 项 3），不再永久等用户。
  bool get terminal =>
      reason == 'invalid-mobile-connection' ||
      reason == 'session-not-found' ||
      reason == 'session-expired' ||
      reason == 'desktop-disconnected';

  @override
  String toString() => message == null ? reason : '$reason: $message';
}

/// V2 relay 客户端：token → WS → auth_init/auth_ack → 心跳 → 事件流。
///
/// 复测修正（「手机显示已连接 relay 但没有会话」的根因之一）：
/// - `auth_init` 带 `role:"terminal"`，`client_ts` 为毫秒（官方 web 终端同款）；
/// - **`pair_status_ack` 驱动状态机**：旧实现只在 `auth_ack` 时看一次 pair_status，
///   之后心跳回 `matched` 也不进入 paired（auth_ack=waiting 时永远卡在等待配对）；
/// - **未配对时出站排队**，`matched` 后冲刷（旧实现直接写 socket，帧进死管道）；
/// - 桌面端只在**自己**进入 paired 后才处理终端的 data 帧（桌面 bundle
///   `WebRemoteControlDeviceTransport.handleMessage`：
///   `t.type==="data"&&this.state==="paired"`），所以上层必须等 paired 再发
///   引导请求并带重试；
/// - 首次等待配对 30s 超时 → 终态失败（桌面端未开远控/被其他终端占用）。
///
/// 重连策略照 asar `WebRemoteControlV2RetryPolicy`：1s×2ⁿ 上限 30s（jitter .2）；
/// KICKED（会话冲突）：60s 内只重试一次（2s+rand3s）。
class ZcodeRelayV2Client {
  ZcodeRelayV2Client({
    required this.apiOrigin,
    required this.tokenProvider,
    Future<RelaySocket> Function(Uri url)? socketFactory,
    this.heartbeatJitter = true,
    this.onLog,
  })  : _socketFactory = socketFactory ??
            ((url) async {
              final ws = await WebSocket.connect(url.toString())
                  .timeout(const Duration(seconds: 15));
              return _IoRelaySocket(ws);
            });

  final String apiOrigin;
  final TerminalTokenProvider tokenProvider;
  final Future<RelaySocket> Function(Uri url) _socketFactory;
  final bool heartbeatJitter;
  final void Function(String line)? onLog;

  final _math = Random.secure();

  final _frames = StreamController<RelayFrame>.broadcast();
  final _stateN = StreamController<RelayState>.broadcast();

  RelaySocket? _socket;
  Timer? _heartbeat;
  Timer? _ackWatchdog;
  Timer? _reconnect;
  Timer? _waitingTimer;
  Timer? _rewaitTimer;
  StreamSubscription<Object?>? _sockSub;
  int _failures = 0;
  DateTime? _lastKickAt;
  DateTime? _lastInboundAt;
  bool _disposed = false;
  bool _userClosed = false;
  bool _wasPaired = false;

  // ---- 复测 #14 项 3：连接稳定性 ----
  /// 单飞连接标记：重连定时器 / KICKED 重试 / 前台恢复可能同时请求 connect，
  /// 并发连接会开两条 socket、双心跳链（孤儿链永不可取消 → 查询帧风暴，
  /// 服务端按协议违规 1002 断开甚至互踢）。
  bool _connecting = false;

  /// 连接进行中又收到重连请求 → 当前连接结束后补一次全新连接。
  bool _reconnectAfter = false;

  /// 连接代际：迟到的旧连接流程凭代际失效自毁。
  int _connectEpoch = 0;

  /// 心跳代际：旧心跳链（定时器引用被覆盖、无法 cancel 的孤儿链）自杀用。
  int _hbGen = 0;

  /// 未配对成功期间连续被踢次数（UI 呈现重试进度用）。
  int _kickStreak = 0;

  /// 本次 KICKED 是否排定了 2~5s 自动重试（false = 60s 窗口内重复被踢，
  /// 已按契约停止自动重连——UI 据此区分「重试中」与「已暂停」）。
  bool _kickAutoRetryScheduled = false;

  String? deviceSid;

  /// 配对设备 mid（WS 入口 `&mid=` 参数；V2 配对 URL 必有，适配器注入）。
  String? deviceMid;
  String? terminalSid;
  RelayState state = RelayState.disconnected;

  /// 最近一次失败分类（原因码 + 文案），供 UI 呈现。
  RelayFailure? lastFailure;

  /// 未配对期间被排队的出站 payload（matched 后冲刷；上限 100）。
  final List<Map<String, dynamic>> _outboundQueue = [];

  /// 入站帧（auth_ack/pair_status_ack/data/error）。
  Stream<RelayFrame> get frames => _frames.stream;
  Stream<RelayState> get stateStream => _stateN.stream;

  /// 本次连接生命周期内是否已完成过配对（区分首连与恢复）。
  bool get wasPaired => _wasPaired;

  /// 当前连续被踢次数（重新配对成功即清零）。
  int get kickRetries => _kickStreak;

  /// 被踢后是否排定了自动重试（false = 已按契约暂停自动重连）。
  bool get kickAutoRetryScheduled => _kickAutoRetryScheduled;

  /// 契约：client_ts 为**秒级** Unix 时间戳（毫秒会被拒收）。
  static int _nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  void _log(String m) => onLog?.call(m);

  /// 连接：token → WS → auth_init → auth_ack。返回 auth_ack 或 error 帧。
  ///
  /// 复测 #14 项 3：**单飞**。已有连接流程在途时不并发开第二条——
  /// 只标记 [_reconnectAfter]，由 finally 补一次全新连接；每个 await 点
  /// 校验连接代际，迟到的旧流程自毁。
  Future<RelayFrame?> connect(String sid, {String? deviceName}) async {
    if (_disposed) return null;
    if (_connecting) {
      _log('connect: 已有连接流程在途 → 结束后自动重连');
      _reconnectAfter = true;
      return null;
    }
    _connecting = true;
    final epoch = ++_connectEpoch;
    bool stale() => _disposed || epoch != _connectEpoch;
    deviceSid = sid;
    _userClosed = false;
    lastFailure = null;
    _setState(RelayState.connecting);
    try {
      // 契约：token 每次建连前重新申请（60s 一次性），URL 从不复用。
      final token = await tokenProvider.fetchToken(apiOrigin);
      if (stale()) return null;
      final wsBase = apiOrigin.replaceFirst(RegExp('^http'), 'ws');
      final url = Uri.parse('$wsBase${ZcodeRelayV2.relayWsPath}')
          .replace(queryParameters: {
        'token': token,
        if (deviceMid != null && deviceMid!.isNotEmpty) 'mid': deviceMid!,
      });
      final sock = await _socketFactory(url);
      if (stale()) {
        await sock.close();
        return null;
      }
      await _attach(sock);
      // 契约：auth_init 只带 device_sid、可选 meta、可选 client_ts（秒级）。
      _setState(RelayState.authenticating);
      _send(jsonEncode({
        'type': 'auth_init',
        'device_sid': sid,
        if (deviceName != null)
          'meta': {'platform': 'android', 'version': '1.0', 'name': deviceName},
        'client_ts': _nowSec(),
      }));
      final ack = await frames
          .firstWhere((f) => f.type == 'auth_ack' || f.type == 'error')
          .timeout(const Duration(seconds: 15));
      if (stale()) {
        await _detachSocket();
        return null;
      }
      if (ack.type == 'error') {
        // 处理已由 _attach 的入站监听完成（error 帧在进 _frames 之前就
        // 走过 _handleRelayError）。此处不能再调一次——旧代码重复调用导致
        // KICKED 双计数、首踢排定的 2~5s 快速重试被第二次调用自己取消。
        return ack;
      }
      terminalSid = ack.raw['terminal_sid'] as String?;
      _failures = 0; // 契约：auth_ack 后退避清零
      _startHeartbeat();
      _applyPairStatus(ack.pairStatus);
      return ack;
    } on RelayAuthRequired {
      if (!stale()) _setState(RelayState.authRequired);
      rethrow;
    } catch (e) {
      if (_disposed) return null;
      _log('connect failed: $e');
      _scheduleReconnect();
      rethrow;
    } finally {
      _connecting = false;
      // 在途期间又有重连请求（resume / 看门狗 / KICKED 重试）→ 补一次全新连接
      if (_reconnectAfter && !_disposed && !_userClosed) {
        _reconnectAfter = false;
        _reconnect?.cancel();
        _reconnect = Timer(const Duration(milliseconds: 300), () {
          if (deviceSid != null && !_disposed && !_userClosed) {
            connect(deviceSid!).catchError((Object _) => null);
          }
        });
      }
    }
  }

  Future<void> _attach(RelaySocket sock) async {
    await _detachSocket();
    _socket = sock;
    _lastInboundAt = DateTime.now();
    _sockSub = sock.stream.listen(
      (data) {
        if (data is! String) return;
        _lastInboundAt = DateTime.now();
        try {
          final j = jsonDecode(data) as Map<String, dynamic>;
          if (j['type'] is! String) return;
          final frame = RelayFrame(j['type'] as String, j);
          switch (frame.type) {
            case 'auth_ack':
            case 'pair_status_ack':
              _applyPairStatus(frame.pairStatus);
            case 'error':
              _handleRelayError(frame);
            case 'auth_challenge':
              // V1 hash 配对专用（proof 挑战）；V2 token 终端直接收 auth_ack。
              _log('auth_challenge（V2 token 终端忽略）');
          }
          if (!_frames.isClosed) _frames.add(frame);
          _resetAckWatchdog();
        } catch (_) {
          // 非 JSON 帧忽略（协议纪律：未知只记录不崩溃）
        }
      },
      onError: (Object e) {
        _log('socket error: $e');
        _handleClosed(sock);
      },
      onDone: () => _handleClosed(sock),
    );
  }

  /// 出站 data 帧。桌面端在 paired 之前会丢弃终端的 data 帧 ——
  /// 未配对时一律排队，`matched` 后冲刷。返回是否已真正发出。
  bool sendData(Map<String, dynamic> payload) {
    if (_disposed || _userClosed) return false;
    if (state != RelayState.paired || _socket == null) {
      if (_outboundQueue.length < 100) {
        _outboundQueue.add(payload);
      } else {
        _log('outbound queue full, dropped ${payload['zcode_type']}');
      }
      return false;
    }
    _send(jsonEncode({
      'type': 'data',
      'payload': payload,
      'client_ts': _nowSec(),
    }));
    return true;
  }

  /// 桥重建/登出时清掉陈旧的排队帧（死桥的 rpc-frame 不应在新配对后重放）。
  void clearOutboundQueue() => _outboundQueue.clear();

  void _flushOutboundQueue() {
    if (_outboundQueue.isEmpty) return;
    final queued = List<Map<String, dynamic>>.from(_outboundQueue);
    _outboundQueue.clear();
    _log('flushing ${queued.length} queued payload(s)');
    for (final p in queued) {
      _send(jsonEncode({'type': 'data', 'payload': p, 'client_ts': _nowSec()}));
    }
  }

  void _applyPairStatus(String? status) {
    _rewaitTimer?.cancel();
    _rewaitTimer = null;
    if (status == 'matched') {
      _waitingTimer?.cancel();
      _waitingTimer = null;
      _failures = 0;
      _kickStreak = 0;
      _kickAutoRetryScheduled = false;
      _lastKickAt = null; // 复测 #12：重新配对成功即清踢出节流
      final rePair = _wasPaired;
      _wasPaired = true;
      final transition = state != RelayState.paired;
      if (transition) _setState(RelayState.paired);
      if (rePair && transition) _log('re-paired');
      _flushOutboundQueue();
      return;
    }
    if (status == 'waiting') {
      _waitingTimer?.cancel();
      if (state != RelayState.waitingPair) _setState(RelayState.waitingPair);
      if (_wasPaired) {
        // 已配对过的终端被桌面端暂时移回 waiting：20s 内未恢复则重建连接
        _rewaitTimer = Timer(const Duration(seconds: 20), () {
          if (state == RelayState.waitingPair && !_disposed && !_userClosed) {
            _log('re-pair stuck in waiting, reconnecting');
            _scheduleReconnect(immediate: true);
          }
        });
      } else {
        // 首次等待配对超时：桌面端未开远控 / 配对被其他终端占用
        _waitingTimer = Timer(const Duration(seconds: 30), () {
          if (state == RelayState.waitingPair &&
              !_wasPaired &&
              !_disposed &&
              !_userClosed) {
            _fail(const RelayFailure(
                'invalid-mobile-connection',
                '桌面端 30 秒内未确认配对（请确认桌面端远控已开启，且没有其他手机/网页终端占用这次配对）'));
          }
        });
      }
    }
  }

  void _handleClosed(RelaySocket sock) {
    if (_socket != sock) return; // 旧 socket 的迟到事件
    _stopTimers();
    if (_disposed || _userClosed) return;
    String? mapped;
    var message = '连接已断开';
    final info = sock is RelaySocketCloseInfo
        ? sock as RelaySocketCloseInfo
        : null;
    if (info != null) {
      switch (info.closeCode) {
        case 4004:
          mapped = 'session-not-found';
        case 4009:
          mapped = 'session-conflict';
        case 4010:
          mapped = 'desktop-disconnected';
        case 4011:
          mapped = 'session-expired';
        case 4012:
          mapped = 'workspace-closed';
        case 4013:
          mapped = 'invalid-mobile-connection';
      }
      if (info.closeReason case final String r when r.isNotEmpty) message = r;
    }
    _log('relay closed code=${info?.closeCode} mapped=$mapped');
    final failure = RelayFailure(mapped ?? 'relay-unavailable', message);
    if (failure.terminal) {
      _fail(failure);
      return;
    }
    // 断线期间排队的控制帧（陈旧 bootstrap/rpc-frame）不冲进重连后的新配对
    _outboundQueue.clear();
    _scheduleReconnect();
  }

  /// 终态失败：停掉一切定时器，呈现原因。
  ///
  /// 复测 #14 项 3：**配对成功后**的终态不再永久等用户——desktop-disconnected
  /// （桌面端远控重启）/ session-expired（服务端会话回收）/ session-not-found
  /// 等都可能自行恢复，30s 周期慢速重试（回前台 [resumeIfNeeded] 立即重试）。
  /// 仅「从未配对过」的等待超时（invalid-mobile-connection）保持等用户动作
  /// ——那通常意味着桌面端根本没开远控，重试无意义。
  void _fail(RelayFailure failure) {
    lastFailure = failure;
    _log('failure: $failure');
    unawaited(_detachSocket());
    _reconnect?.cancel();
    _reconnect = null;
    _outboundQueue.clear();
    _setState(RelayState.failed);
    final recoverable = _wasPaired &&
        !_disposed &&
        !_userClosed &&
        failure.reason != 'invalid-mobile-connection';
    if (recoverable) {
      _reconnect = Timer(const Duration(seconds: 30), () {
        if (deviceSid != null && !_disposed && !_userClosed) {
          connect(deviceSid!).catchError((Object _) => null);
        }
      });
    }
  }

  void _handleRelayError(RelayFrame frame) {
    final code = frame.errorCode ?? 'UNKNOWN';
    final message = frame.raw['message']?.toString();
    if (code == 'KICKED') {
      // 会话冲突（同一配对已有其他终端在线）。契约：首次延迟 2~5s 随机、
      // 换新 token 重连**一次**；60s 内再次收到 → 停止自动重连，transport
      // 置 kicked（关掉占用的其他远控页面后回前台/手动重连恢复）。
      final now = DateTime.now();
      final last = _lastKickAt;
      _lastKickAt = now;
      _kickStreak++;
      lastFailure = RelayFailure('session-conflict', message ?? 'KICKED');
      _stopTimers();
      // 复测 #14 项 3：被踢期间的排队帧（陈旧的 bootstrap/rpc-frame）不得在
      // 新配对建立时冲进桌面端——matched 的自动冲刷发生在 adapter 清队之前。
      _outboundQueue.clear();
      unawaited(_detachSocket());
      final firstInWindow =
          last == null || now.difference(last).inMilliseconds >= 60000;
      _kickAutoRetryScheduled = false;
      if (!_disposed && !_userClosed && firstInWindow) {
        _kickAutoRetryScheduled = true;
        _reconnect?.cancel();
        _reconnect = Timer(
            Duration(milliseconds: 2000 + _math.nextInt(3001)),
            () => deviceSid != null ? connect(deviceSid!) : null);
      }
      _setState(RelayState.kicked);
      return;
    }
    // 凭据类错误：重连无意义，停在 authRequired 等用户重授权；
    // 其余（INTERNAL 等）走退避重连。
    if (code == 'AUTH_FAILED' || code == 'WRONG_PARAM') {
      lastFailure = RelayFailure('invalid-mobile-connection', message ?? code);
      _stopTimers();
      unawaited(_detachSocket());
      _setState(RelayState.authRequired);
      return;
    }
    if (code == 'DEVICE_OFFLINE') {
      lastFailure = RelayFailure('desktop-disconnected', message ?? code);
      if (!_wasPaired) {
        _fail(lastFailure!);
        return;
      }
    }
    _scheduleReconnect();
  }

  void _send(String s) => _socket?.add(s);

  void _startHeartbeat() {
    _heartbeat?.cancel();
    // 复测 #14 项 3：代际令牌——旧链的挂起定时器引用可能被新链覆盖（无法
    // cancel），靠代际比对让孤儿链在下次触发时自灭，杜绝双链查询帧风暴。
    final gen = ++_hbGen;
    void schedule() {
      var ms = ZcodeRelayV2.heartbeatBaseMs;
      if (heartbeatJitter) {
        final jitter = (ms * 0.2).floor();
        ms += _math.nextInt(jitter * 2 + 1) - jitter;
      }
      _heartbeat = Timer(Duration(milliseconds: ms), () {
        if (_disposed || _userClosed || gen != _hbGen) return;
        if (state != RelayState.paired && state != RelayState.waitingPair) return;
        _send(jsonEncode({
          'type': 'pair_status_query',
          'client_ts': _nowSec(),
        }));
        schedule();
      });
    }

    schedule();
    _resetAckWatchdog();
  }

  /// 契约：独立 15s ACK watchdog —— 15s 无任何入站帧（auth_ack /
  /// pair_status_ack / data / error 都算 ACK）→ 判定链路死亡，立即重建。
  void _resetAckWatchdog() {
    _ackWatchdog?.cancel();
    _ackWatchdog = Timer(ZcodeRelayV2.ackWatchdog, () {
      if (_disposed || _userClosed) return;
      _log('ack watchdog: 15s 无入站帧 → 链路死亡，重建');
      _setState(RelayState.reconnecting);
      _scheduleReconnect(immediate: true);
    });
  }

  void _stopTimers() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _ackWatchdog?.cancel();
    _ackWatchdog = null;
    _waitingTimer?.cancel();
    _waitingTimer = null;
    _rewaitTimer?.cancel();
    _rewaitTimer = null;
  }

  void _scheduleReconnect({bool immediate = false}) {
    if (_disposed || _userClosed) return;
    unawaited(_detachSocket());
    _setState(RelayState.reconnecting);
    _reconnect?.cancel();
    // 契约：1s 起、上限 30s、带 jitter 的指数退避（auth_ack 后清零）。
    final base = (ZcodeRelayV2.reconnectInitialMs << min(_failures++, 16))
        .clamp(ZcodeRelayV2.reconnectInitialMs, ZcodeRelayV2.reconnectMaxMs);
    final jitter = base * 0.2; // ±20%（asar WebRemoteControlV2RetryPolicy）
    final delay = immediate
        ? const Duration(milliseconds: 300)
        : Duration(
            milliseconds:
                (base + (_math.nextDouble() * 2 - 1) * jitter).round());
    _reconnect = Timer(delay, () {
      if (deviceSid != null) connect(deviceSid!).catchError((Object _) => null);
    });
  }

  Future<void> _detachSocket() async {
    _stopTimers();
    final sub = _sockSub;
    _sockSub = null;
    final sock = _socket;
    _socket = null;
    await sub?.cancel();
    await sock?.close();
  }

  void _setState(RelayState s) {
    if (state == s) return;
    state = s;
    if (!_stateN.isClosed) _stateN.add(s);
  }

  /// 用户主动断开（切设备/登出）—— 不触发自动重连。
  Future<void> disconnect() async {
    _userClosed = true;
    _failures = 0;
    _wasPaired = false;
    _kickStreak = 0;
    _reconnectAfter = false;
    _connectEpoch++; // 在途连接流程自毁
    _reconnect?.cancel();
    _reconnect = null;
    _outboundQueue.clear();
    await _detachSocket();
    _setState(RelayState.disconnected);
  }

  /// 复测 #12 —— 前台恢复（App 切出再回来）时的链路自愈：
  /// - 后台期间 socket 被系统挂断 → 常见终态（desktop-disconnected /
  ///   session-expired 等 [RelayFailure.terminal]）不自动重连，回来后永远
  ///   停在 failed——这里解除节流立即重连；
  /// - kicked 被节流卡住 → 同样立即重试；
  /// - 仍显示 paired 但入站帧已停 >20s（半死链路）→ 立即重建。
  /// 用户主动断开（[_userClosed]）时不动作。
  void resumeIfNeeded() {
    if (_disposed || _userClosed || deviceSid == null) return;
    if (_connecting) {
      // 复测 #14 项 3：连接已在进行中 → 不并发第二条（单飞），结束后自动补连
      _log('resume: 连接流程在途 → 结束后重连');
      _reconnectAfter = true;
      return;
    }
    if (state == RelayState.paired) {
      final last = _lastInboundAt;
      final stale = last == null ||
          DateTime.now().difference(last) > const Duration(seconds: 20);
      if (!stale) return; // 链路健康：心跳自然会验证
      _log('resume: paired 但入站停摆 >20s → 重建链路');
      _scheduleReconnect(immediate: true);
      return;
    }
    _log('resume: state=$state → 立即重连');
    _lastKickAt = null; // 解除踢出节流（切出期间占用方可能已退出）
    lastFailure = null;
    _reconnect?.cancel();
    _reconnect = null;
    unawaited(_detachSocket());
    _setState(RelayState.connecting);
    _reconnect = Timer(
        const Duration(milliseconds: 300),
        () => deviceSid != null ? connect(deviceSid!) : null);
  }

  Future<void> dispose() async {
    _disposed = true;
    _reconnect?.cancel();
    await _detachSocket();
    await _frames.close();
    await _stateN.close();
  }
}

enum RelayState {
  disconnected,

  /// token/WS 建立中（fetchToken → WebSocket connect）。
  connecting,

  /// WS 已连、auth_init 已发，等 auth_ack（配对状态机第二段）。
  authenticating,
  waitingPair,
  paired,
  authRequired,
  kicked,
  reconnecting,

  /// 严重失败（[ZcodeRelayV2Client.lastFailure] 给出原因）：配对凭据失效 /
  /// 桌面端不在线 / 等待配对超时。配对过一次后按 30s 周期慢速自动重试
  /// （复测 #14 项 3）；仅从未配对成功的等待超时需用户先开桌面端远控。
  failed,
}

class RelayAuthRequired implements Exception {
  RelayAuthRequired(this.message);
  final String message;
  @override
  String toString() => 'RelayAuthRequired: $message';
}

class RelayUnavailable implements Exception {
  RelayUnavailable(this.message);
  final String message;
  @override
  String toString() => 'RelayUnavailable: $message';
}

class RelayProtocolError implements Exception {
  RelayProtocolError(this.message);
  final String message;
  @override
  String toString() => 'RelayProtocolError: $message';
}
