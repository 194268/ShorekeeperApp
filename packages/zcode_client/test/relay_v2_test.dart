// V2 relay 握手/心跳/KICKED 协议测试（asar 实证 schema 的 Dart 实现验收）
import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:zcode_client/zcode_client.dart';

import 'pair_url_test.dart';

class _FakeTokenProvider implements TerminalTokenProvider {
  @override
  Future<String> fetchToken(String apiOrigin) async => 'A' * 21 + 'g';
}

void main() {
  test('auth_init → auth_ack(matched) 握手 + 心跳帧形状', () async {
    ScriptedSocket? captured;
    final relay = ZcodeRelayV2Client(
      apiOrigin: 'https://relay.test',
      tokenProvider: _FakeTokenProvider(),
      socketFactory: (url) async {
        expect(url.host, 'relay.test');
        expect(url.path, ZcodeRelayV2.relayWsPath);
        expect(url.queryParameters['token'], 'A' * 21 + 'g');
        return captured = ScriptedSocket();
      },
    );

    final connectF = relay.connect('SID123', deviceName: 'test-phone');
    // 让出事件循环：connect 首个 await（token fetch）需 microtask 续跑
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    // auth_init 帧形状（asar strict schema）
    final init = jsonDecode(captured!.sent.first) as Map<String, dynamic>;
    expect(init['type'], 'auth_init');
    expect(init['device_sid'], 'SID123');
    expect((init['meta'] as Map)['platform'], 'android');
    expect(init['client_ts'], isA<int>());

    // 服务端 ack
    captured!.pushJson({
      'type': 'auth_ack',
      'device_sid': 'SID123',
      'terminal_sid': 'TSID9',
      'pair_status': 'matched',
    });
    final ack = await connectF.timeout(const Duration(seconds: 3));
    expect(ack, isNotNull);
    expect(ack!.type, 'auth_ack');
    expect(relay.state, RelayState.paired);
    expect(relay.terminalSid, 'TSID9');

    // 出站 data 帧 → {type:"data", payload:{...}, client_ts}
    relay.sendData({'zcode_type': 'workspace-list-request', 'requestId': 'r1'});
    final dataFrame = jsonDecode(captured!.sent.last) as Map<String, dynamic>;
    expect(dataFrame['type'], 'data');
    expect((dataFrame['payload'] as Map)['zcode_type'], 'workspace-list-request');

    await relay.dispose();
  });

  test('error{code:KICKED} → RelayState.kicked', () async {
    ScriptedSocket? captured;
    final relay = ZcodeRelayV2Client(
      apiOrigin: 'https://relay.test',
      tokenProvider: _FakeTokenProvider(),
      socketFactory: (url) async => captured = ScriptedSocket(),
    );
    final connectF = relay.connect('S1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    captured!.pushJson({
      'type': 'error',
      'code': 'KICKED',
      'message': 'session conflict',
    });
    final f = await connectF.timeout(const Duration(seconds: 3));
    expect(f!.type, 'error');
    expect(relay.state, RelayState.kicked);
    await relay.dispose();
  });

  test('AUTH_FAILED → authRequired 状态', () async {
    ScriptedSocket? captured;
    final relay = ZcodeRelayV2Client(
      apiOrigin: 'https://relay.test',
      tokenProvider: _FakeTokenProvider(),
      socketFactory: (url) async => captured = ScriptedSocket(),
    );
    final connectF = relay.connect('S2');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    captured!.pushJson({'type': 'error', 'code': 'AUTH_FAILED'});
    await connectF.timeout(const Duration(seconds: 3));
    expect(relay.state, RelayState.authRequired);
    await relay.dispose();
  });

  test('复测 #12：kicked 后 resumeIfNeeded 解除节流立即重连（切出再回来自愈）', () async {
    var created = 0;
    ScriptedSocket? captured;
    final relay = ZcodeRelayV2Client(
      apiOrigin: 'https://relay.test',
      tokenProvider: _FakeTokenProvider(),
      socketFactory: (url) async {
        created++;
        return captured = ScriptedSocket();
      },
    );
    final connectF = relay.connect('S9');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    captured!.pushJson({'type': 'error', 'code': 'KICKED', 'message': 'x'});
    await connectF.timeout(const Duration(seconds: 3));
    expect(relay.state, RelayState.kicked);

    // 用户切出 App 再回来（配对占用方可能已退出）→ resume 必须立即重连
    relay.resumeIfNeeded();
    final sw2 = Stopwatch()..start();
    while (created < 2 && sw2.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(created, 2, reason: '回前台必须新建 socket 立即重连（旧实现停在 kicked 永不自愈）');
    await relay.dispose();
  });

  test('复测 #12：terminal failed（desktop-disconnected）后 resumeIfNeeded 重连', () async {
    var created = 0;
    ScriptedSocket? captured;
    final relay = ZcodeRelayV2Client(
      apiOrigin: 'https://relay.test',
      tokenProvider: _FakeTokenProvider(),
      socketFactory: (url) async {
        created++;
        return captured = ScriptedSocket();
      },
    );
    final connectF = relay.connect('S10');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    // 设备离线（未配过对）→ 终态 failed，旧实现永不重连
    captured!.pushJson({'type': 'error', 'code': 'DEVICE_OFFLINE'});
    await connectF.timeout(const Duration(seconds: 3));
    expect(relay.state, RelayState.failed);
    relay.resumeIfNeeded();
    final sw2 = Stopwatch()..start();
    while (created < 2 && sw2.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(created, 2, reason: '后台挂断的终态失败在回前台时必须自愈');
    await relay.dispose();
  });
}
