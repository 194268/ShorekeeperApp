/// Layer 3（复测 #10 重写）—— 工作区桥上的 **通道 RPC** 客户端。
///
/// 复测根因：adapter 旧实现在桥内发裸 JSON-RPC UTF-8 字节，而桌面桥期望
/// 「通道 RPC」二进制值流 —— 三个独立参照（官方 Web 远控页提取、鸿蒙原生栈、
/// 社区可工作实现 ALI2580/zcode_remote）全部走通道 RPC。jsonrpc 形态的
/// `v4/*` 方法表只存在于桌面网关→工作区运行时的**内部面**，移动端永远
/// 等不到它的应答。
///
/// 线格式 = 桌面 `ChannelServer`/`ChannelClient`（main bundle chunk-2TPXA5T3）
/// 的原始 body —— 桌面主进程把每条 MessagePort 消息原样封成一个 rpc-frame：
/// ```
/// 请求 = value([reqType, reqId, channel, name]) + value(arg)
///   reqType: 100 promise / 101 cancel / 102 event-listen / 103 dispose
/// 响应 = value([respType, reqId, …]) + value(data)
///   respType: 200 initialize / 201 success / 202 error / 203 errorObj /
///             204 event-fire / 205 event-listen 失败
/// 宿主 ChannelServer 构造即发 `[200]`（单元素数组），早于任何 call。
/// ```
///
/// 桥上无 13 字节 IPC 分帧 —— 每个 rpc-frame 逻辑消息 = 一个通道体。
library;

import 'dart:async';
import 'dart:typed_data';

import 'ipc_codec.dart'; // 复用值编码（writeValue/readValue/IpcReader 与桌面 serialize/deserialize 同构）

/// 通道名（web client `Wb` 枚举 + chunk-YNR7T4V4 `kfe` 全集精选）。
class ZChannel {
  ZChannel._();

  static const zcodeAgent = 'zcode-agent';
  static const zcodeSession = 'zcode-session';
  static const zcodeTask = 'zcode-task';
  static const file = 'file';
  static const windowController = 'window-controller';

  // 复测 #0 功能补齐（kfe 通道全集里的名字）：
  static const usageStats = 'usage-stats';
  static const modelSelection = 'model-selection';
  static const offPeakTask = 'off-peak-task';

  // 复测 #15（D7e 白名单实证）：git（分支选择）与 prompt-attachment-transfer
  // 之外的附件走 zcode-agent 面，无需新通道。
  static const git = 'git';
}

/// 通道 RPC 客户端。
class ChannelClient {
  ChannelClient({required this.sendBody, this.onLog});

  final void Function(Uint8List body) sendBody;
  final void Function(String line)? onLog;

  int _lastRequestId = 0;

  /// 必须在构造时就存在：宿主一连上桥就推 `[200]` Initialize，往往**早于**
  /// 第一个 call —— 懒创建会漏接，之后每个 call 都等到 30s 超时。
  final Completer<void> _initialized = Completer<void>();
  final _handlers = <int, void Function(int type, Object? data)>{};
  final _pending = <int, Completer<dynamic>>{};

  /// 桥是否已收到宿主 Initialize（诊断用）。
  bool get isReady => _initialized.isCompleted;

  /// 等待中的 promise 调用数（诊断用）。
  int get pendingCalls => _pending.length;

  Future<void> get ready => _initialized.future;

  /// 桥字节 → 通道帧（rpc-frame 组装完成后调用）。
  void handleMessage(Uint8List body) {
    try {
      final r = IpcReader(body);
      final header = readValue(r);
      if (header is! List || header.isEmpty || header[0] is! num) {
        onLog?.call('[ipc] 帧头非数组');
        return;
      }
      final type = (header[0] as num).toInt();
      if (type == 200) {
        // initialize（桌面宿主 ChannelServer 构造即发 `[200]`——合法单元素帧，
        // 曾被误判畸形导致列表永远为空）
        onLog?.call('[ipc] initialized');
        if (!_initialized.isCompleted) _initialized.complete();
        return;
      }
      if (header.length < 2 || header[1] is! num) return;
      final id = (header[1] as num).toInt();
      final data = r.eof ? null : readValue(r);
      if (type == 205) {
        onLog?.call('[ipc] event listen failed id=$id: $data');
        _handlers.remove(id);
        return;
      }
      _handlers[id]?.call(type, data);
    } on Object catch (e) {
      onLog?.call('[ipc] 帧解码失败: $e');
    }
  }

  Future<dynamic> call(
    String channel,
    String method,
    List<Object?> args, {
    Duration timeout = const Duration(seconds: 30),
  }) {
    return ready.timeout(const Duration(seconds: 30), onTimeout: () {
      throw TimeoutException('channel init timeout（桌面未发 Initialize）');
    }).then((_) {
      if (_disposed) throw StateError('channel disposed');
      final id = ++_lastRequestId;
      final completer = Completer<dynamic>();
      _pending[id] = completer;
      _handlers[id] = (type, data) {
        switch (type) {
          case 201:
            _handlers.remove(id);
            _pending.remove(id);
            if (!completer.isCompleted) completer.complete(data);
          case 202:
            _handlers.remove(id);
            _pending.remove(id);
            final message =
                data is Map ? (data['message'] ?? data).toString() : '$data';
            if (!completer.isCompleted) {
              completer.completeError(ChannelRpcError(message, data));
            }
          case 203:
            _handlers.remove(id);
            _pending.remove(id);
            if (!completer.isCompleted) {
              completer.completeError(ChannelRpcError('$data', data));
            }
        }
      };
      onLog?.call('[ipc] call $channel.$method id=$id');
      _sendRequest(100, id, channel, method, args);
      return completer.future.timeout(timeout, onTimeout: () {
        _handlers.remove(id);
        _pending.remove(id);
        throw TimeoutException('$channel.$method 超时（${timeout.inSeconds}s）');
      });
    });
  }

  /// 订阅通道事件；返回取消函数（发送 dispose）。
  void Function() addEventListener(
    String channel,
    String event,
    void Function(Object? event) onEvent, {
    Object? arg,
  }) {
    final id = ++_lastRequestId;
    var sent = false;
    var cancelled = false;
    _handlers[id] = (type, data) {
      if (type == 204) onEvent(data);
    };
    ready.then((_) {
      if (cancelled || _disposed) return;
      sent = true;
      onLog?.call('[ipc] listen $channel.$event id=$id');
      _sendRequest(102, id, channel, event, arg);
    });
    return () {
      cancelled = true;
      _handlers.remove(id);
      if (sent && !_disposed) _sendRequest(103, id, channel, event, null);
    };
  }

  void _sendRequest(int reqType, int id, String channel, String name, Object? arg) {
    final b = BytesBuilder();
    writeValue(b, <Object?>[reqType, id, channel, name]);
    writeValue(b, arg);
    sendBody(b.toBytes());
  }

  bool _disposed = false;

  /// 桥断开：立刻 fail 所有在途调用（不等超时），清空事件监听。
  void dispose() {
    _disposed = true;
    _handlers.clear();
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('workspace bridge closed'));
      }
    }
    _pending.clear();
  }
}

class ChannelRpcError implements Exception {
  ChannelRpcError(this.message, [this.data]);

  final String message;
  final Object? data;

  @override
  String toString() => 'ChannelRpcError: $message';
}
