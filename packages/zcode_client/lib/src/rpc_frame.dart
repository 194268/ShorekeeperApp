/// Layer 2 —— rpc-frame 大消息分片/重组（asar ground truth，chunk-YNR7T4V4.js）：
///
/// 帧字段（Zod schema `By`/`Zy`，.strict()）：
/// ```
/// rpc-frame      {zcode_type, bridgeSessionId, bridgeGeneration?, recoveryId?,
///                 seq, messageSeq, fragmentIndex, fragmentCount, messageBytes,
///                 checksum:{algorithm:"crc32", value:/^[0-9a-f]{8}$/}, dataBase64}
/// rpc-frame-ack  {zcode_type, bridgeSessionId, bridgeGeneration?, recoveryId?,
///                 ackMessageSeq}
/// ```
/// 常量（`Go`）：maxPhysicalFrameBytes=1MB（dataBase64 上限）、maxMessageBytes=16MB、
/// maxFragments=64、assemblyTimeoutMs=30000。
/// 约束：fragmentIndex < fragmentCount ≤ 64；fragmentCount ≤ messageBytes
/// （非空分片不得超出消息字节数）；收齐后整消息 CRC32 校验；收齐必须回 ack。
///
/// bridgeSessionId：`^[A-Za-z0-9._~-]+$`，1..256 字符（`Ko`，transportIdMaxChars）。
/// seq/messageSeq/ackMessageSeq：正整数；bridgeGeneration：非负整数。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'crc32.dart';

/// 帧常量（asar `Go`/`Ee` 实证值）。
class RpcFrameConst {
  RpcFrameConst._();

  /// 单物理帧 dataBase64 最大字节（Ee.maxFrameBytes = 1MB）。
  static const maxPhysicalFrameBytes = 1024 * 1024;

  /// 整消息上限 16MB。
  static const maxMessageBytes = 16 * 1024 * 1024;

  /// 最多 64 片。
  static const maxFragments = 64;

  /// 分片组装超时 30s（超时丢弃半成品消息）。
  static const assemblyTimeoutMs = 30000;

  /// 发送分片大小（512KB：官方值出现在文档与多客户端实现，物理上限 1MB 内取保守值）。
  static const fragmentChunkBytes = 512 * 1024;
}

/// 校验 bridgeSessionId 形状（`Ko`：^[A-Za-z0-9._~-]+$，≤256 字符）。
bool isValidBridgeSessionId(String s) =>
    s.isNotEmpty && s.length <= 256 && RegExp(r'^[A-Za-z0-9._~-]+$').hasMatch(s);

/// 出站：一个待发送的逻辑消息。
class OutgoingRpcMessage {
  OutgoingRpcMessage(this.bytes, this.messageSeq);
  final Uint8List bytes;
  final int messageSeq;

  int get messageBytes => bytes.length;
}

/// Layer 2 发送器：逻辑消息 → rpc-frame JSON 帧序列（含 checksum/dataBase64）。
/// seq = 通道级连续序号（从 1 起，供 gap 检测）；messageSeq = 逻辑消息号（从 1 起）。
class RpcFrameEncoder {
  RpcFrameEncoder({this.bridgeSessionId, this.bridgeGeneration, this.recoveryId});

  final String? bridgeSessionId;
  final int? bridgeGeneration;
  final String? recoveryId;

  int _seq = 0;

  /// 分片并发帧。整消息超过 16MB 或需要 >64 片时抛 [RpcFrameError]。
  List<Map<String, dynamic>> encode(OutgoingRpcMessage msg) {
    if (msg.messageBytes > RpcFrameConst.maxMessageBytes) {
      throw RpcFrameError('消息 ${msg.messageBytes}B 超过 16MB 上限');
    }
    final chunk = RpcFrameConst.fragmentChunkBytes;
    var fragmentCount = (msg.messageBytes + chunk - 1) ~/ chunk;
    if (msg.messageBytes == 0) fragmentCount = 0;
    if (fragmentCount > RpcFrameConst.maxFragments) {
      throw RpcFrameError('分片数 $fragmentCount 超过 64 上限');
    }
    final checksum = crc32Hex(msg.bytes);
    final frames = <Map<String, dynamic>>[];
    for (var i = 0; i < fragmentCount; i++) {
      final start = i * chunk;
      final end = (start + chunk).clamp(0, msg.messageBytes);
      final slice = Uint8List.sublistView(msg.bytes, start, end);
      frames.add(_frame(
        seq: ++_seq, // 通道级连续序号
        messageSeq: msg.messageSeq,
        fragmentIndex: i,
        fragmentCount: fragmentCount,
        messageBytes: msg.messageBytes,
        checksum: checksum,
        dataBase64: base64Encode(slice),
      ));
    }
    return frames;
  }

  /// 收齐回执帧（收到完整消息后必须回，否则对端重传）。
  Map<String, dynamic> ackFrame(int ackMessageSeq) => {
        'zcode_type': 'rpc-frame-ack',
        if (bridgeSessionId != null) 'bridgeSessionId': bridgeSessionId,
        if (bridgeGeneration != null) 'bridgeGeneration': bridgeGeneration,
        if (recoveryId != null) 'recoveryId': recoveryId,
        'ackMessageSeq': ackMessageSeq,
      };

  Map<String, dynamic> _frame({
    required int seq,
    required int messageSeq,
    required int fragmentIndex,
    required int fragmentCount,
    required int messageBytes,
    required String checksum,
    required String dataBase64,
  }) =>
      {
        'zcode_type': 'rpc-frame',
        if (bridgeSessionId != null) 'bridgeSessionId': bridgeSessionId,
        if (bridgeGeneration != null) 'bridgeGeneration': bridgeGeneration,
        if (recoveryId != null) 'recoveryId': recoveryId,
        'seq': seq,
        'messageSeq': messageSeq,
        'fragmentIndex': fragmentIndex,
        'fragmentCount': fragmentCount,
        'messageBytes': messageBytes,
        'checksum': {'algorithm': 'crc32', 'value': checksum},
        'dataBase64': dataBase64,
      };
}

class RpcFrameError implements Exception {
  RpcFrameError(this.message);
  final String message;
  @override
  String toString() => 'RpcFrameError: $message';
}

/// Layer 2 接收器：分片 → 完整消息（超时 30s 丢弃；CRC32 校验）。
///
/// ACK 语义（桌面 `processAck` 源码实证，复测修正）：
/// `ackMessageSeq=N` 是**累积确认**——「messageSeq ≤ N 的消息已全部收齐」；
/// 桌面据此释放重传批次，ACK 了尚未完整收齐的序号会丢数据，ACK 了它还没
/// 发完的序号直接 `futureAck` 把桥降级。所以：
/// - 只有**整条消息组装完成**才推进 ACK；
/// - 推进到「从首见 messageSeq 起连续完成」的最高序号（中间有洞不越过）；
/// - 部分到达不 ACK（旧实现回「已见最大序号」是错的）。
///
/// seq 跳变 → [onGap]（调用方发 bridge-degraded）。
class RpcFrameAssembler {
  RpcFrameAssembler({this.onComplete, this.onGap});

  /// 组装完成回调（bytes, messageSeq）。
  void Function(Uint8List bytes, int messageSeq)? onComplete;

  /// seq 跳变回调（gap 检测，调用方发 bridge-degraded）。
  void Function(int seq, int expectedSeq)? onGap;

  final Map<int, _Assembly> _pending = {};
  final Set<int> _completed = {};

  /// 累积 ACK 水位（≤ 该值的消息已全部收齐）。
  int _ackUpto = 0;

  /// 本桥首见的 messageSeq（ACK 连续区间的起点；桌面从 1 起编号线性递增）。
  int? _baseSeq;
  int? _expectedSeq;

  /// 当前应回发的累积 ackMessageSeq（已连续收齐的最高序号）。
  int get ackMessageSeq => _ackUpto;

  /// 喂入一个 rpc-frame payload（已从 relay data 帧解出 zcode_type 层）。
  /// 返回需要回发的 ackMessageSeq（累积水位**前进**时非 null；部分到达/
  /// 重复帧返回 null）。
  int? ingest(Map<String, dynamic> frame) {
    final type = frame['zcode_type']?.toString();
    if (type != 'rpc-frame') return null;
    final seq = _intOf(frame['seq']);
    if (seq != null) {
      if (_expectedSeq != null && seq > _expectedSeq!) {
        onGap?.call(seq, _expectedSeq!);
      }
      _expectedSeq = seq + 1;
    }
    final messageSeq = _intOf(frame['messageSeq']);
    if (messageSeq == null || messageSeq <= 0) {
      throw RpcFrameError('messageSeq 非法');
    }
    // 累积水位起点 = 本桥**首个到达**（哪怕只是分片）的 messageSeq（桌面从 1 起）。
    // 不能等「首个组装完成」再定起点：若 1、2 是多片而 3 是单片，先完成的 3 会把
    // 水位推到 3，桌面据此释放 1..3 的重传 → 1、2 永久丢失。
    final base = _baseSeq;
    if (base == null || messageSeq < base) _baseSeq = messageSeq;
    // 重复帧（对端未及时收到 ACK 的重传）：只重发 ACK，不再向上投递
    if (_completed.contains(messageSeq)) return _ackUpto == 0 ? null : _ackUpto;
    final fragmentIndex = _intOf(frame['fragmentIndex']) ?? -1;
    final fragmentCount = _intOf(frame['fragmentCount']) ?? -1;
    final messageBytes = _intOf(frame['messageBytes']) ?? -1;
    final dataB64 = frame['dataBase64']?.toString() ?? '';
    final checksum = (frame['checksum'] as Map<String, dynamic>?)?['value']?.toString() ?? '';

    if (fragmentCount <= 0 || fragmentCount > RpcFrameConst.maxFragments) {
      throw RpcFrameError('fragmentCount 越界：$fragmentCount');
    }
    if (fragmentIndex < 0 || fragmentIndex >= fragmentCount) {
      throw RpcFrameError('fragmentIndex 必须小于 fragmentCount');
    }
    if (messageBytes <= 0 || messageBytes > RpcFrameConst.maxMessageBytes) {
      throw RpcFrameError('messageBytes 越界：$messageBytes');
    }
    if (fragmentCount > messageBytes) {
      throw RpcFrameError('非空分片数超出消息字节数');
    }
    if (!RegExp(r'^[0-9a-f]{8}$').hasMatch(checksum)) {
      throw RpcFrameError('checksum 形状非法（需 8 位小写 hex）');
    }

    final bytes = base64Decode(dataB64);
    // 分片大小由发送方决定（官方实现对端按物理帧预算填充，不保证 512KB 对齐）：
    // 不做任何按假定片长的截断，按 index 原样拼接后校验总长。
    if (bytes.isEmpty || bytes.length > messageBytes) {
      throw RpcFrameError('分片长度非法：${bytes.length} / $messageBytes');
    }

    final asm = _pending.putIfAbsent(
        messageSeq,
        () => _Assembly(
            fragmentCount: fragmentCount,
            messageBytes: messageBytes,
            checksum: checksum,
            at: DateTime.now()));
    if (asm.fragmentCount != fragmentCount || asm.messageBytes != messageBytes) {
      _pending.remove(messageSeq);
      throw RpcFrameError('同一 messageSeq 的分片元数据不一致');
    }
    asm.parts[fragmentIndex] = bytes;

    if (asm.parts.length < fragmentCount) return null; // 未收齐：不 ACK

    _pending.remove(messageSeq);
    final full = Uint8List(messageBytes);
    var offset = 0;
    for (var i = 0; i < fragmentCount; i++) {
      final p = asm.parts[i]!;
      if (offset + p.length > messageBytes) {
        throw RpcFrameError('分片总长超出 messageBytes（messageSeq=$messageSeq）');
      }
      full.setRange(offset, offset + p.length, p);
      offset += p.length;
    }
    if (offset != messageBytes) {
      throw RpcFrameError('分片总长不足：$offset / $messageBytes（messageSeq=$messageSeq）');
    }
    final actual = crc32Hex(full);
    if (actual != asm.checksum) {
      throw RpcFrameError('CRC32 校验失败：expect=${asm.checksum} actual=$actual');
    }
    _completed.add(messageSeq);
    int? ack;
    // 推进累积水位：从起点起连续完成才前进
    while (_completed.contains(_ackUpto == 0 ? _baseSeq : _ackUpto + 1)) {
      _ackUpto = _ackUpto == 0 ? _baseSeq! : _ackUpto + 1;
      ack = _ackUpto;
    }
    onComplete?.call(full, messageSeq);
    return ack;
  }

  /// 30s 组装超时清扫（调用方低频触发即可）。
  void sweepTimeouts({Duration limit = const Duration(
      milliseconds: RpcFrameConst.assemblyTimeoutMs)}) {
    final now = DateTime.now();
    _pending.removeWhere((_, a) => now.difference(a.at) > limit);
  }

  int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
}

class _Assembly {
  _Assembly({
    required this.fragmentCount,
    required this.messageBytes,
    required this.checksum,
    required this.at,
  });
  final int fragmentCount;
  final int messageBytes;
  final String checksum;
  final DateTime at;
  final Map<int, Uint8List> parts = {};
}
