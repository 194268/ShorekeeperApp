/// Layer 3 —— IPC/Channel 二进制编解码（docs/phase0/03 §2，Zemote 对官方
/// Web 远控页的完整逆向 + 本地 asar 通道名交叉印证：zcode-agent / zcode-session /
/// zcode-task / file system terminal git git-checkpoint setting credential）。
///
/// 值编码：7-bit varint(LE) + 类型标签
/// ```
/// Undefined=0 / String=1 / Buffer=2 / VSBuffer=3 / Array=4 / Object=5(JSON串) / Int=6
/// ```
/// 帧结构（首字节 = 消息类型）：
/// ```
/// 终端 → 工作区：100 request[promiseId, channel, method, args…]
///              101 cancel [promiseId]
///              102 event-listen [channel, eventName, promiseId?]
///              103 dispose [promiseId]
/// 工作区 → 终端：200 initialize（ACK，含响应头）
///              201 success [promiseId, value]
///              202 error   [promiseId, message]
///              203 errorObj[promiseId, obj]
///              204 event-fire [channel, eventName, args…]
/// ```
library;

import 'dart:convert';
import 'dart:typed_data';

/// 值类型标签。
enum IpcType { undefined, string, buffer, vsbuffer, array, object, int_ }

extension IpcTypeX on IpcType {
  int get tag => switch (this) {
        IpcType.undefined => 0,
        IpcType.string => 1,
        IpcType.buffer => 2,
        IpcType.vsbuffer => 3,
        IpcType.array => 4,
        IpcType.object => 5,
        IpcType.int_ => 6,
      };
}

/// 帧消息类型常量（Zemote 逆向实证）。
class IpcMsg {
  IpcMsg._();

  // 终端 → 工作区
  static const request = 100;
  static const cancel = 101;
  static const eventListen = 102;
  static const dispose = 103;

  // 工作区 → 终端
  static const initialize = 200;
  static const success = 201;
  static const error = 202;
  static const errorObj = 203;
  static const eventFire = 204;
}

// ---------------- varint ----------------

void _writeVarint(BytesBuilder b, int v) {
  var x = v;
  while (x >= 0x80) {
    b.addByte((x & 0x7F) | 0x80);
    x >>>= 7;
  }
  b.addByte(x);
}

class IpcReader {
  IpcReader(this.data);
  final Uint8List data;
  int pos = 0;

  int varint() {
    var shift = 0, result = 0;
    while (true) {
      if (pos >= data.length) throw IpcCodecError('varint 越界');
      final b = data[pos++];
      result |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) break;
      shift += 7;
      if (shift > 63) throw IpcCodecError('varint 过长');
    }
    return result;
  }

  int byte() {
    if (pos >= data.length) throw IpcCodecError('byte 越界');
    return data[pos++];
  }

  Uint8List take(int n) {
    if (pos + n > data.length) throw IpcCodecError('take($n) 越界');
    final out = Uint8List.sublistView(data, pos, pos + n);
    pos += n;
    return out;
  }

  bool get eof => pos >= data.length;
}

// ---------------- 值编解码 ----------------

/// 动态值（IPC 域）：null / String / Uint8List / List / Map / int。
///
/// 整数规则对齐桌面 `serialize`：仅 32 位整数走 Int 标签（`(e|0)===e`），其余
/// （如毫秒时间戳）按 JSON 对象承载 —— 桌面反序列化用 32 位位运算读 varint，
/// 超出 int32 的整数走标签 6 会被截断。负数以无符号 32 位 varint 写出。
void writeValue(BytesBuilder b, Object? v) {
  switch (v) {
    case null:
      b.addByte(IpcType.undefined.tag);
    case int():
      if (v >= -0x80000000 && v <= 0x7FFFFFFF) {
        b.addByte(IpcType.int_.tag);
        _writeVarint(b, v & 0xFFFFFFFF);
        break;
      }
      _writeJson(b, v);
    case String():
      b.addByte(IpcType.string.tag);
      final utf8b = utf8.encode(v);
      _writeVarint(b, utf8b.length);
      b.add(utf8b);
    case Uint8List():
      b.addByte(IpcType.buffer.tag);
      _writeVarint(b, v.length);
      b.add(v);
    case List():
      b.addByte(IpcType.array.tag);
      _writeVarint(b, v.length);
      for (final item in v) {
        writeValue(b, item);
      }
    case Map():
      // Object 以 JSON 串承载（标签 5）—— 官方行为：复杂对象走 JSON
      _writeJson(b, v);
    default:
      // 其余类型一律 JSON 串
      _writeJson(b, v);
  }
}

void _writeJson(BytesBuilder b, Object? v) {
  final s = utf8.encode(jsonEncode(v));
  b.addByte(IpcType.object.tag);
  _writeVarint(b, s.length);
  b.add(s);
}

Object? readValue(IpcReader r) {
  final tag = r.byte();
  switch (tag) {
    case 0:
      return null;
    case 1:
      final n = r.varint();
      return utf8.decode(r.take(n));
    case 2:
    case 3: // buffer / vsbuffer 同形（原始字节）
      final n = r.varint();
      return r.take(n);
    case 4:
      final n = r.varint();
      return List<Object?>.generate(n, (_) => readValue(r));
    case 5:
      final n = r.varint();
      return jsonDecode(utf8.decode(r.take(n)));
    case 6:
      // 无符号 varint → 32 位补码还原（桌面 `(b&127)<<t` 位运算语义）
      final v = r.varint();
      return v >= 0x80000000 ? v - 0x100000000 : v;
    default:
      throw IpcCodecError('未知值类型标签 $tag');
  }
}

// ---------------- 帧编解码 ----------------

/// 终端 → 工作区：request 帧。
Uint8List encodeRequest(
    {required int promiseId, required String channel, required String method,
    List<Object?> args = const []}) {
  final b = BytesBuilder();
  b.addByte(IpcMsg.request);
  _writeVarint(b, promiseId);
  writeValue(b, channel);
  writeValue(b, method);
  for (final a in args) {
    writeValue(b, a);
  }
  return b.toBytes();
}

/// 终端 → 工作区：cancel 帧。
Uint8List encodeCancel(int promiseId) {
  final b = BytesBuilder();
  b.addByte(IpcMsg.cancel);
  _writeVarint(b, promiseId);
  return b.toBytes();
}

/// 终端 → 工作区：event-listen 帧。
Uint8List encodeEventListen(
    {required String channel, required String eventName}) {
  final b = BytesBuilder();
  b.addByte(IpcMsg.eventListen);
  writeValue(b, channel);
  writeValue(b, eventName);
  return b.toBytes();
}

/// 解码入站帧（工作区 → 终端）。未知类型只记录不崩溃（返回 [IpcUnknownFrame]）。
IpcFrame decodeFrame(Uint8List data) {
  final r = IpcReader(data);
  final type = r.byte();
  switch (type) {
    case IpcMsg.initialize:
      // 响应头初始化（无固定载荷形状，保留原始余量）
      return IpcInitializeFrame();
    case IpcMsg.success:
      final promiseId = r.varint();
      final value = r.eof ? null : readValue(r);
      return IpcSuccessFrame(promiseId, value);
    case IpcMsg.error:
      final promiseId = r.varint();
      final message = r.eof ? '' : readValue(r)?.toString() ?? '';
      return IpcErrorFrame(promiseId, message);
    case IpcMsg.errorObj:
      final promiseId = r.varint();
      final obj = r.eof ? null : readValue(r);
      return IpcErrorObjFrame(promiseId, obj);
    case IpcMsg.eventFire:
      final channel = readValue(r)?.toString() ?? '';
      final eventName = r.eof ? '' : readValue(r)?.toString() ?? '';
      final args = <Object?>[];
      while (!r.eof) {
        args.add(readValue(r));
      }
      return IpcEventFireFrame(channel, eventName, args);
    case IpcMsg.request:
    case IpcMsg.cancel:
    case IpcMsg.dispose:
    case IpcMsg.eventListen:
      // 工作区不会发这些方向；万一收到，记录原始类型
      return IpcUnknownFrame(type, data);
    default:
      return IpcUnknownFrame(type, data);
  }
}

class IpcCodecError implements Exception {
  IpcCodecError(this.message);
  final String message;
  @override
  String toString() => 'IpcCodecError: $message';
}

/// 入站帧基类。
sealed class IpcFrame {}

class IpcInitializeFrame extends IpcFrame {}

class IpcSuccessFrame extends IpcFrame {
  IpcSuccessFrame(this.promiseId, this.value);
  final int promiseId;
  final Object? value;
}

class IpcErrorFrame extends IpcFrame {
  IpcErrorFrame(this.promiseId, this.message);
  final int promiseId;
  final String message;
}

class IpcErrorObjFrame extends IpcFrame {
  IpcErrorObjFrame(this.promiseId, this.obj);
  final int promiseId;
  final Object? obj;
}

class IpcEventFireFrame extends IpcFrame {
  IpcEventFireFrame(this.channel, this.eventName, this.args);
  final String channel;
  final String eventName;
  final List<Object?> args;
}

class IpcUnknownFrame extends IpcFrame {
  IpcUnknownFrame(this.type, this.raw);
  final int type;
  final Uint8List raw;
}

/// 通道枚举（asar 交叉印证全集；V4 会话相关走 zcode-task / zcode-session）。
class IpcChannels {
  IpcChannels._();

  static const fileSystem = 'file system';
  static const terminal = 'terminal';
  static const git = 'git';
  static const gitCheckpoint = 'git-checkpoint';
  static const setting = 'setting';
  static const credential = 'credential';
  static const zcodeAgent = 'zcode-agent';
  static const zcodeSession = 'zcode-session';
  static const zcodeTask = 'zcode-task';
}
