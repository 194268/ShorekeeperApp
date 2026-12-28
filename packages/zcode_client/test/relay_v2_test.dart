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
  test('auth_init → auth_ack(matched) 握手 + 心跳帧形状（契约字段集）', () async {
    ScriptedSocket? captured;
    final relay = ZcodeRelayV2Client(
      apiOrigin: 'https://relay.test',
      tokenProvider: _FakeTokenProvider(),
      socketFactory: (url) async {
        expect(url.host, 'relay.test');
        expect(url.path, ZcodeRelayV2.relayWsPath);
        expect(url.queryParameters['token'], 'A' * 21 + 'g');
        expect(url.queryParameters['mid'], 'MID-42',
            reason: '契约：WS 入口必须带 &mid=');
        return captured = ScriptedSocket();
      },
    );
    relay.deviceMid = 'MID-42';

    final connectF = relay.connect('SID123', deviceName: 'test-phone');
    // 让出事件循环：connect 首个 await（token fetch）需 microtask 续跑
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    // auth_init 帧形状（契约：只带 device_sid、可选 meta、可选 client_ts 秒级）
    final init = jsonDecode(captured!.sent.first) as Map<String, dynamic>;
    expect(init['type'], 'auth_init');
    expect(init['device_sid'], 'SID123');
    expect((init['meta'] as Map)['platform'], 'android');
    expect(init.containsKey('role'), isFalse, reason: '契约：auth_init 不带 role');
    expect(init['client_ts'], lessThan(100000000000),
        reason: '契约：client_ts 为秒级（毫秒会被拒收）');
    expect(relay.state, RelayState.authenticating,
        reason: '配对状态机：connecting → authenticating → waiting/matched');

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

    // 出站 data 帧 → {type:"data", payload:{...}, client_ts 秒级}
    relay.sendData({'zcode_type': 'workspace-list-request', 'requestId': 'r1'});
    final dataFrame = jsonDecode(captured!.sent.last) as Map<String, dynamic>;
    expect(dataFrame['type'], 'data');
    expect((dataFrame['payload'] as Map)['zcode_type'], 'workspace-list-request');
    expect((dataFrame['client_ts'] as int), lessThan(100000000000));

    await relay.dispose();
  });

  test('契约：心跳 pair_status_query 不带 device_sid', () async {
    ScriptedSocket? captured;
    final relay = ZcodeRelayV2Client(
      apiOrigin: 'https://relay.test',
      tokenProvider: _FakeTokenProvider(),
      heartbeatJitter: false, // 固定 5s，首个心跳尽快可断言
      socketFactory: (url) async => captured = ScriptedSocket(),
    );
    final connectF = relay.connect('HB1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    captured!.pushJson({'type': 'auth_ack', 'pair_status': 'waiting'});
    await connectF.timeout(const Duration(seconds: 3));
    // 心跳基频 5s —— 等 5.5s 内第一个 pair_status_query
    final sw2 = Stopwatch()..start();
    Map<String, dynamic>? hb;
    while (sw2.elapsedMilliseconds < 6000) {
      for (final raw in captured!.sent) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        if (j['type'] == 'pair_status_query') hb = j;
      }
      if (hb != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(hb, isNotNull, reason: '5s 心跳必须发出 pair_status_query');
    expect(hb!.containsKey('device_sid'), isFalse,
        reason: '契约：pair_status_query 不带 device_sid');
    expect(hb['client_ts'], lessThan(100000000000));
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

  test('契约：KICKED 有界重试——首次排 2~5s 重试，60s 内再踢即停（不排定时器）', () async {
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
    final connectF1 = relay.connect('KB1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sw = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    // 第一次被踢 → 2~5s 自动重试排定
    captured!.pushJson({'type': 'error', 'code': 'KICKED', 'message': 'x'});
    await connectF1.timeout(const Duration(seconds: 3));
    expect(relay.state, RelayState.kicked);
    expect(relay.kickRetries, 1);
    expect(relay.kickAutoRetryScheduled, isTrue,
        reason: '首次 KICKED：契约要求 2~5s 随机延迟后换 token 重连一次');
    // 让自动重试真正跑起来（2~5s 窗口）→ 第二条连接建立
    final sw2 = Stopwatch()..start();
    while (created < 2 && sw2.elapsedMilliseconds < 6000) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(created, 2, reason: '首次被踢必须自动重试一次');
    // 第二次被踢（60s 窗口内）→ 停止自动重连：不再排定时器
    final sw3 = Stopwatch()..start();
    while (captured!.sent.isEmpty && sw3.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final connectF2 = relay.frames
        .firstWhere((f) => f.type == 'error')
        .timeout(const Duration(seconds: 3));
    captured!.pushJson({'type': 'error', 'code': 'KICKED', 'message': 'y'});
    await connectF2;
    expect(relay.state, RelayState.kicked);
    expect(relay.kickRetries, 2);
    expect(relay.kickAutoRetryScheduled, isFalse,
        reason: '契约：60s 内再次收到 KICKED → 停止自动重连，transport 置 kicked');
    // 5.5s（超过重试上限窗口）内不得再建新 socket
    await Future<void>.delayed(const Duration(milliseconds: 5500));
    expect(created, 2, reason: '重复被踢后必须停止自动重连');
    await relay.dispose();
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('契约常量：watchdog 15s / 心跳 5s / 退避 1s→30s', () {
    expect(ZcodeRelayV2.ackWatchdog, const Duration(seconds: 15));
    expect(ZcodeRelayV2.heartbeatBaseMs, 5000);
    expect(ZcodeRelayV2.reconnectInitialMs, 1000);
    expect(ZcodeRelayV2.reconnectMaxMs, 30000);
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
