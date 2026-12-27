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

/// 带服务端关闭码的假 socket（模拟 4010 desktop-disconnected 等终态断开）。
class _CodedSocket extends ScriptedSocket implements RelaySocketCloseInfo {
  _CodedSocket(this.closeCode, this.closeReason);
  @override
  final int? closeCode;
  @override
  final String? closeReason;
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

  // ═══ 复测 #14 项 3：波动后自动重连（单飞 / KICKED 清队 / 自愈） ═══

  test('复测 #14：连接在途时 resume 不并发第二条（单飞）', () async {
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
    final connectF = relay.connect('SF1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(created, 1, reason: '连接流程已开第一条 socket（auth_init 已发）');

    // 在途时回前台 → 单飞：不允许立刻开第二条 socket
    relay.resumeIfNeeded();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(created, 1, reason: '连接在途期间 resume 只能标记，不得并发第二条');

    // 原连接完成配对后，finally 必须补一次全新连接（resume 的请求不丢）
    captured!.pushJson({
      'type': 'auth_ack',
      'pair_status': 'matched',
    });
    await connectF.timeout(const Duration(seconds: 3));
    final sw2 = Stopwatch()..start();
    while (created < 2 && sw2.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(created, 2, reason: '在途期间的 resume 请求必须在连接结束后补连');
    await relay.dispose();
  });

  test('复测 #14：被踢时清空排队帧——陈旧控制帧不得冲进新配对', () async {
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
    final connectF = relay.connect('KQ1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    // 先 waiting（排队一条帧），再被踢
    captured!.pushJson({'type': 'auth_ack', 'pair_status': 'waiting'});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    relay.sendData({'zcode_type': 'bootstrap-request', 'requestId': 'stale'});
    captured!.pushJson({'type': 'error', 'code': 'KICKED', 'message': 'x'});
    // connect() 在首个 auth_ack(waiting) 即返回；KICKED 由事件流单独处理
    final f = await connectF.timeout(const Duration(seconds: 3));
    expect(f!.type, 'auth_ack');
    expect(relay.state, RelayState.kicked);
    expect(relay.kickRetries, 1);

    // 重连并配对成功 → matched 自动冲刷队列，但队列已被清空
    relay.resumeIfNeeded();
    final sw2 = Stopwatch()..start();
    while (created < 2 && sw2.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(created, 2);
    final sw3 = Stopwatch()..start();
    while (relay.state != RelayState.paired && sw3.elapsedMilliseconds < 3000) {
      captured!.pushJson({'type': 'auth_ack', 'pair_status': 'matched'});
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(relay.state, RelayState.paired);
    expect(relay.kickRetries, 0, reason: '重新配对成功即清连踢计数');
    final staleFlushed =
        captured!.sent.any((raw) => raw.contains('"requestId":"stale"'));
    expect(staleFlushed, isFalse, reason: '被踢前的陈旧排队帧不得在新配对后重放');
    await relay.dispose();
  });

  test('复测 #14：配对后 terminal 级断开（4010 desktop-disconnected）→ failed 但保持可自愈', () async {
    var created = 0;
    ScriptedSocket? captured;
    final relay = ZcodeRelayV2Client(
      apiOrigin: 'https://relay.test',
      tokenProvider: _FakeTokenProvider(),
      socketFactory: (url) async {
        created++;
        return captured = _CodedSocket(4010, 'desktop-disconnected');
      },
    );
    final connectF = relay.connect('TD1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    captured!.pushJson({'type': 'auth_ack', 'pair_status': 'matched'});
    await connectF.timeout(const Duration(seconds: 3));
    expect(relay.state, RelayState.paired);
    expect(relay.wasPaired, isTrue);

    // 服务端以 4010 关闭（桌面端远控重启）→ failed，但 wasPaired 后有 30s 慢速自愈
    await captured!.close();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(relay.state, RelayState.failed);
    expect(relay.lastFailure?.reason, 'desktop-disconnected');

    // 回前台 → 立即重连（不再永久等用户）
    relay.resumeIfNeeded();
    final sw2 = Stopwatch()..start();
    while (created < 2 && sw2.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(created, 2, reason: '配对后的 desktop-disconnected 必须可自愈重连');
    await relay.dispose();
  });
}
