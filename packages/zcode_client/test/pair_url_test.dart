// 配对 URL 双代解析 + relay 帧协议测试
import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:zcode_client/zcode_client.dart';

void main() {
  group('tryParsePairUrl · V1', () {
    test('https + sid/hash/t（13 位毫秒）→ V1', () {
      final p = tryParsePairUrl(
          'https://myhost.example.com:8443/?sid=abc123&hash=HMACKEY&t=1734567890123');
      expect(p, isNotNull);
      expect(p!.isV1, isTrue);
      expect(p.sid, 'abc123');
      expect(p.hash, 'HMACKEY');
      expect(p.t, 1734567890123);
      expect(p.host, 'myhost.example.com');
      expect(p.port, 8443);
    });

    test('10 位秒时间戳也合法（Zemote 规则）', () {
      final p = tryParsePairUrl('https://h.example.com/?sid=s&hash=h&t=1734567890');
      expect(p, isNotNull);
      expect(p!.t, 1734567890);
    });

    test('Tailscale 私网 http 允许（明文仅私网）', () {
      final p = tryParsePairUrl('http://100.102.28.66:3080/?sid=s&hash=h&t=1');
      expect(p, isNotNull);
      expect(p!.isV1, isTrue);
    });

    test('公网 http 明文拒绝', () => expect(
        tryParsePairUrl('http://evil.example.com/?sid=s&hash=h&t=1'), isNull));

    test('缺 hash / t 不可解析 → 拒绝', () {
      expect(tryParsePairUrl('https://h.com/?sid=s&t=1'), isNull);
      expect(tryParsePairUrl('https://h.com/?sid=s&hash=h&t=abc'), isNull);
      expect(tryParsePairUrl('https://h.com/?hash=h&t=1'), isNull);
    });
  });

  group('tryParsePairUrl · V2', () {
    // 真实形态来自 need/zcodeurl.txt（V2：/remote/v4 + sid + mid，无 hash/t）——
    // 测试用同构占位值，不落任何真实凭据。
    test('remote/v4 + sid + mid → V2', () {
      final p = tryParsePairUrl('https://zcode.z.ai/remote/v4'
          '?app_version=1.9.3&sid=SID123&mid=MID456&name=DESKTOP-HOME');
      expect(p, isNotNull);
      expect(p!.isV2, isTrue);
      expect(p.sid, 'SID123');
      expect(p.mid, 'MID456');
      expect(p.name, 'DESKTOP-HOME');
      expect(p.hash, isNull);
      expect(p.t, isNull);
    });

    test('V2 缺 mid → 拒绝', () => expect(
        tryParsePairUrl('https://zcode.z.ai/remote/v4?sid=S&app_version=1'),
        isNull));

    test('垃圾输入全部安全拒绝', () {
      expect(tryParsePairUrl(''), isNull);
      expect(tryParsePairUrl('not a url'), isNull);
      expect(tryParsePairUrl('::::'), isNull);
    });
  });

  group('isPrivateHost', () {
    test('Tailscale CGNAT 100.64/10', () {
      expect(isPrivateHost('100.102.28.66'), isTrue);
      expect(isPrivateHost('100.127.0.1'), isTrue); // 100.64/10 上界 100.127.255.255
      expect(isPrivateHost('100.64.0.0'), isTrue);
      expect(isPrivateHost('100.128.0.0'), isFalse); // 超出 /10
      expect(isPrivateHost('100.32.0.1'), isFalse); // 100.32 不在 100.64-127
    });
    test('RFC1918 + loopback + localhost', () {
      expect(isPrivateHost('10.0.0.1'), isTrue);
      expect(isPrivateHost('192.168.1.5'), isTrue);
      expect(isPrivateHost('172.20.1.1'), isTrue);
      expect(isPrivateHost('172.32.1.1'), isFalse);
      expect(isPrivateHost('127.0.0.1'), isTrue);
      expect(isPrivateHost('localhost'), isTrue);
      expect(isPrivateHost('8.8.8.8'), isFalse);
    });
  });
}

/// RelaySocket 假件：回放脚本化入站帧。
class ScriptedSocket implements RelaySocket {
  final _ctrl = StreamController<Object?>.broadcast();
  final List<String> sent = [];

  void pushJson(Map<String, dynamic> j) => _ctrl.add(jsonEncode(j));

  @override
  Stream<Object?> get stream => _ctrl.stream;

  @override
  void add(Object data) => sent.add(data.toString());

  @override
  Future<void> close() async => _ctrl.close();
}
