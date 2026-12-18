/// ZCode V2 云 relay 客户端 —— 帧协议以本地桌面版 app.asar 反编译 schema 为准
/// （docs/phase0/03 §2；asar 偏移 ~321.5M `parseWebRemoteControlRelayV2*`）。
///
/// 帧为扁平 JSON：
/// 出站 `auth_init{device_sid, meta?, client_ts?}` / `pair_status_query{client_ts?}` /
///      `data{payload, client_ts?}`
/// 入站 `auth_ack{device_sid, terminal_sid?, pair_status: waiting|matched, server_ts?}` /
///      `pair_status_ack{terminal_sid?, pair_status, server_ts?}` /
///      `data{payload, server_ts?}` /
///      `error{code: AUTH_FAILED|WRONG_PARAM|KICKED|INTERNAL|DEVICE_OFFLINE, message?, server_ts?}`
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

class _IoRelaySocket implements RelaySocket {
  _IoRelaySocket(this._ws);
  final WebSocket _ws;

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

/// V2 relay 客户端：token → WS → auth_init/auth_ack → 心跳 → 事件流。
///
/// 重连策略照 asar `WebRemoteControlV2RetryPolicy`：1s×2ⁿ 上限 30s（jitter .2）；
/// KICKED 终态（会话冲突）：60s 内只重试一次（2s+rand3s）。
class ZcodeRelayV2Client {
  ZcodeRelayV2Client({
    required this.apiOrigin,
    required this.tokenProvider,
    Future<RelaySocket> Function(Uri url)? socketFactory,
    this.heartbeatJitter = true,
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
  final _math = Random.secure();

  final _frames = StreamController<RelayFrame>.broadcast();
  final _stateN = StreamController<RelayState>.broadcast();

  RelaySocket? _socket;
  Timer? _heartbeat;
  Timer? _ackWatchdog;
  Timer? _reconnect;
  StreamSubscription<Object?>? _sockSub;
  int _failures = 0;
  DateTime? _lastKickAt;
  bool _disposed = false;
  bool _userClosed = false;

  String? deviceSid;
  String? terminalSid;
  RelayState state = RelayState.disconnected;

  /// 入站帧（auth_ack/pair_status_ack/data/error）。
  Stream<RelayFrame> get frames => _frames.stream;
  Stream<RelayState> get stateStream => _stateN.stream;

  Future<RelayFrame?> connect(String sid, {String? deviceName}) async {
    deviceSid = sid;
    _userClosed = false;
    _setState(RelayState.connecting);
    try {
      final token = await tokenProvider.fetchToken(apiOrigin);
      final wsBase = apiOrigin.replaceFirst(RegExp('^http'), 'ws');
      final url = Uri.parse('$wsBase${ZcodeRelayV2.relayWsPath}?token=$token');
      final sock = await _socketFactory(url);
      await _attach(sock);
      _send(jsonEncode({
        'type': 'auth_init',
        'device_sid': sid,
        if (deviceName != null)
          'meta': {'platform': 'android', 'version': '1.0', 'name': deviceName},
        'client_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      }));
      final ack = await frames
          .firstWhere((f) => f.type == 'auth_ack' || f.type == 'error')
          .timeout(const Duration(seconds: 15));
      if (ack.type == 'error') {
        _handleRelayError(ack);
        return ack;
      }
      terminalSid = ack.raw['terminal_sid'] as String?;
      _startHeartbeat();
      _setState(ack.pairStatus == 'matched'
          ? RelayState.paired
          : RelayState.waitingPair);
      return ack;
    } on RelayAuthRequired {
      _setState(RelayState.authRequired);
      rethrow;
    } catch (e) {
      if (_disposed) return null;
      _scheduleReconnect();
      rethrow;
    }
  }

  Future<void> _attach(RelaySocket sock) async {
    await _detachSocket();
    _socket = sock;
    _sockSub = sock.stream.listen(
      (data) {
        if (data is! String) return;
        try {
          final j = jsonDecode(data) as Map<String, dynamic>;
          final frame = RelayFrame(j['type']?.toString() ?? 'unknown', j);
          _frames.add(frame);
          if (frame.type == 'error') _handleRelayError(frame);
          _resetAckWatchdog();
        } catch (_) {
          // 非 JSON 帧忽略（协议纪律：未知只记录不崩溃）
        }
      },
      onError: (Object e) {
        _scheduleReconnect();
      },
      onDone: () => _scheduleReconnect(),
    );
  }

  void _handleRelayError(RelayFrame frame) {
    if (frame.errorCode == 'KICKED') {
      // 终态：会话冲突。60s 内只重试一次。
      final now = DateTime.now();
      final last = _lastKickAt;
      _lastKickAt = now;
      _setState(RelayState.kicked);
      final skip = last != null && now.difference(last).inMilliseconds < 60000;
      if (!skip && !_disposed && !_userClosed) {
        _reconnect?.cancel();
        _reconnect = Timer(
          Duration(milliseconds: 2000 + _math.nextInt(3001)),
          () => deviceSid != null ? connect(deviceSid!) : null,
        );
      }
      return;
    }
    // 凭据类错误：重连无意义，停在 authRequired 等用户重授权；
    // 其余（INTERNAL 等）走退避重连。
    if (frame.errorCode == 'AUTH_FAILED' || frame.errorCode == 'WRONG_PARAM') {
      _setState(RelayState.authRequired);
      return;
    }
    _scheduleReconnect();
  }

  /// 出站 data 帧（payload 内层为 zcode_type 消息/rpc-frame）。
  void sendData(Map<String, dynamic> payload) {
    _send(jsonEncode({
      'type': 'data',
      'payload': payload,
      'client_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    }));
  }

  void _send(String s) => _socket?.add(s);

  void _startHeartbeat() {
    _heartbeat?.cancel();
    void schedule() {
      var ms = ZcodeRelayV2.heartbeatBaseMs;
      if (heartbeatJitter) {
        final jitter = (ms * 0.2).floor();
        ms += _math.nextInt(jitter * 2 + 1) - jitter;
      }
      _heartbeat = Timer(Duration(milliseconds: ms), () {
        if (_disposed || _socket == null) return;
        _send(jsonEncode({
          'type': 'pair_status_query',
          'client_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        }));
        schedule();
      });
    }

    schedule();
    _resetAckWatchdog();
  }

  /// 30s 无任何入站帧 → 视为链路死亡，重连。
  void _resetAckWatchdog() {
    _ackWatchdog?.cancel();
    _ackWatchdog = Timer(const Duration(seconds: 30), () {
      if (_disposed || _userClosed) return;
      _setState(RelayState.reconnecting);
      _scheduleReconnect(immediate: true);
    });
  }

  void _scheduleReconnect({bool immediate = false}) {
    if (_disposed || _userClosed) return;
    _detachSocket();
    _setState(RelayState.reconnecting);
    _reconnect?.cancel();
    final delay = immediate
        ? const Duration(milliseconds: 300)
        : Duration(
            milliseconds: (ZcodeRelayV2.reconnectInitialMs <<
                    min(_failures++, 16))
                .clamp(ZcodeRelayV2.reconnectInitialMs, ZcodeRelayV2.reconnectMaxMs));
    _reconnect = Timer(delay, () {
      if (deviceSid != null) connect(deviceSid!).catchError((Object _) => null);
    });
  }

  Future<void> _detachSocket() async {
    _heartbeat?.cancel();
    _ackWatchdog?.cancel();
    await _sockSub?.cancel();
    _sockSub = null;
    await _socket?.close();
    _socket = null;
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
    await _detachSocket();
    _setState(RelayState.disconnected);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _detachSocket();
    _reconnect?.cancel();
    await _frames.close();
    await _stateN.close();
  }
}

enum RelayState {
  disconnected,
  connecting,
  waitingPair,
  paired,
  authRequired,
  kicked,
  reconnecting,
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
