/// CRC32（IEEE 802.3，多项式 0xEDB88320）—— rpc-frame checksum 用的 8 位小写 hex。
/// 纯 Dart 表驱动实现，零外部依赖。
library;

import 'dart:typed_data';

final List<int> _table = () {
  final t = List<int>.filled(256, 0);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) == 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
    t[n] = c;
  }
  return t;
}();

/// CRC32 值（unsigned 32 位）。
int crc32(Uint8List bytes) {
  var crc = 0xFFFFFFFF;
  for (var i = 0; i < bytes.length; i++) {
    crc = _table[(crc ^ bytes[i]) & 0xFF] ^ (crc >>> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// rpc-frame checksum.value 形状：8 位小写 hex（schema regex `^[0-9a-f]{8}$`）。
String crc32Hex(Uint8List bytes) => crc32(bytes).toRadixString(16).padLeft(8, '0');
