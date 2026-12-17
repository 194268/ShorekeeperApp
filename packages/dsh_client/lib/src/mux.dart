/// /api/remote.mux WebSocket 流复用。
///
/// 帧协议（exact-keys 强校验，违反即服务端 1008 断连）：
/// - 上行：open{type,streamId,endpoint,payload} / item{type,streamId,value} /
///   end{type,streamId} / cancel{type,streamId}
/// - 下行：item{type,streamId,value} / end{type,streamId} /
///   error{type,streamId,error{code,message,details}}
/// - `$events` 流首帧 = 服务端 ready{clientId,host{home}}；后续 waterfall/emit/cancel。
library;

import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class MuxServerFrame {
  MuxServerFrame({required this.type, required this.streamId, this.value, this.error});
  final String type; // item | end | error
  final String streamId;
  final Object? value;
  final Map<String, dynamic>? error;
}

class MuxStreamEvent {
  MuxStreamEvent({required this.streamId, required this.frame});
  final String streamId;
  final MuxServerFrame frame;
}

/// 单条 mux 连接的管理器。
class DshMux {
  DshMux({
    required this.wsUrl,
    required this.cookieHeader,
    this.onLog,
  });

  final Uri wsUrl;

  /// 会话 cookie（登录后可更新，重连自动携带）。
  String cookieHeader;
  final void Function(String message)? onLog;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  final _eventsController = StreamController<MuxServerFrame>.broadcast();
  final Map<String, StreamController<Object?>> _streams = {};
  int _nextStreamId = 1;
  bool _disposed = false;

  /// 所有服务端帧（含 $events 的 ready/waterfall）—— 适配器层做路由。
  Stream<MuxServerFrame> get frames => _eventsController.stream;

  bool get isConnected => _channel != null && !_disposed;

  Future<void> connect() async {
    if (_disposed) return;
    // 认证 cookie 必须在 WS 握手时携带（webserver fence 校验 Host+cookie）。
    final ch = IOWebSocketChannel.connect(
      wsUrl,
      headers: {'cookie': cookieHeader},
      pingInterval: const Duration(seconds: 15),
    );
    _channel = ch;
    await ch.ready.catchError((Object e) {
      _channel = null;
      throw e;
    });
    _sub = ch.stream.listen(
      _onData,
      onError: (Object e) => _teardown(),
      onDone: _teardown,
      cancelOnError: true,
    );
  }

  void _onData(dynamic data) {
    final text = data is String ? data : utf8.decode(data as List<int>);
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return; // 非 JSON 帧：丢弃（源码同款纪律）
    }
    if (decoded is! Map<String, dynamic>) return;
    final type = decoded['type'];
    final streamId = decoded['streamId'];
    if (type is! String || streamId is! String) return;
    final frame = MuxServerFrame(
      type: type,
      streamId: streamId,
      value: decoded['value'],
      error: decoded['error'] is Map<String, dynamic>
          ? decoded['error'] as Map<String, dynamic>
          : null,
    );
    _eventsController.add(frame);
    _streams[streamId]?.add(frame.value);
    if (frame.type == 'end' || frame.type == 'error') {
      final c = _streams.remove(streamId);
      if (frame.type == 'error') {
        c?.addError(MuxStreamError(frame.error?['code']?.toString(),
            frame.error?['message']?.toString() ?? 'stream error'));
      }
      unawaited(c?.close());
    }
  }

  void _teardown() {
    _channel = null;
    _sub?.cancel();
    _sub = null;
    for (final c in _streams.values) {
      c.addError(const MuxStreamError('disconnected', 'socket closed'));
      unawaited(c.close());
    }
    _streams.clear();
    if (!_eventsController.isClosed) {
      _eventsController
          .add(MuxServerFrame(type: 'socket-closed', streamId: ''));
    }
  }

  /// 打开一条下行流；返回该流的 item 值流（end/error 时关闭/报错）。
  Stream<Object?> open(String endpoint, Map<String, Object?> payload) {
    if (_disposed) {
      return Stream.error(const MuxStreamError('disposed', 'mux disposed'));
    }
    final streamId = 'sk-${_nextStreamId++}';
    final controller = StreamController<Object?>.broadcast(onCancel: () {
      _send({'type': 'cancel', 'streamId': streamId});
      _streams.remove(streamId);
    });
    _streams[streamId] = controller;
    _send({'type': 'open', 'streamId': streamId, 'endpoint': endpoint, 'payload': payload});
    return controller.stream;
  }

  /// 打开流并捕获首帧作请求应答（用于需要单值的场景）。
  Future<Object?> openFirst(String endpoint, Map<String, Object?> payload,
      {Duration timeout = const Duration(seconds: 15)}) {
    return open(endpoint, payload).first.timeout(timeout);
  }

  void _send(Map<String, Object?> frame) {
    final ch = _channel;
    if (ch == null || _disposed) return;
    onLog?.call('mux>> ${jsonEncode(frame).substring(0, frame.length.clamp(0, 200))}');
    ch.sink.add(jsonEncode(frame));
  }

  /// socket-closed 后由上层调用以重建。
  Future<void> reconnect() async {
    _teardown();
    await connect();
  }

  Future<void> dispose() async {
    _disposed = true;
    _teardown();
    await _eventsController.close();
    await _channel?.sink.close();
  }
}

class MuxStreamError implements Exception {
  const MuxStreamError(this.code, this.message);
  final String? code;
  final String message;
  @override
  String toString() => 'MuxStreamError(${code ?? '—'}): $message';
}
