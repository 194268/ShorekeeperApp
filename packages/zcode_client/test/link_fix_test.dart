// 「已连接 relay 但尚无会话」复测根因的回归测试（桌面 main/host bundle 实证语义）。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:zcode_client/zcode_client.dart';

import 'pair_url_test.dart';

class _FakeTokenProvider implements TerminalTokenProvider {
  @override
  Future<String> fetchToken(String apiOrigin) async => 'A' * 21 + 'g';
}

/// 等到 socket 上出现第 [n] 帧（从 1 数）。
Future<Map<String, dynamic>> _frameN(ScriptedSocket s, int n) async {
  final sw = Stopwatch()..start();
  while (s.sent.length < n && sw.elapsedMilliseconds < 2000) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(s.sent.length, greaterThanOrEqualTo(n));
  return jsonDecode(s.sent[n - 1]) as Map<String, dynamic>;
}

/// 通道体：value([type, id, ...]) + value(data)（桌面 ChannelServer 原始 body）。
Uint8List _body(List<Object?> header, [Object? data, bool withData = true]) {
  final b = BytesBuilder();
  writeValue(b, header);
  if (withData) writeValue(b, data);
  return b.toBytes();
}

void main() {
  group('relay：pair_status_ack 驱动状态机 + 未配对出站排队', () {
    test('auth_ack(waiting) 不算配对；pair_status_ack(matched) 才进入 paired 并冲刷排队帧', () async {
      final sock = ScriptedSocket();
      final relay = ZcodeRelayV2Client(
        apiOrigin: 'https://relay.test',
        tokenProvider: _FakeTokenProvider(),
        socketFactory: (url) async => sock,
      );
      final states = <RelayState>[];
      relay.stateStream.listen(states.add);
      final connectF = relay.connect('SID-W');
      await _frameN(sock, 1); // auth_init
      sock.pushJson({
        'type': 'auth_ack',
        'device_sid': 'SID-W',
        'terminal_sid': 'T1',
        'pair_status': 'waiting',
      });
      await connectF;
      await Future<void>.delayed(Duration.zero);
      expect(relay.state, RelayState.waitingPair);
      expect(relay.wasPaired, isFalse);

      // 未配对：不出站，排队
      expect(relay.sendData({'zcode_type': 'bootstrap-request', 'requestId': 'a'}),
          isFalse);
      expect(relay.sendData({'zcode_type': 'bootstrap-request', 'requestId': 'b'}),
          isFalse);
      expect(sock.sent, hasLength(1));

      // 心跳应答 matched → paired + 冲刷（保持顺序）
      sock.pushJson({'type': 'pair_status_ack', 'pair_status': 'matched'});
      await Future<void>.delayed(Duration.zero);
      expect(relay.state, RelayState.paired);
      expect(relay.wasPaired, isTrue);
      final f2 = await _frameN(sock, 2);
      final f3 = await _frameN(sock, 3);
      expect(f2['type'], 'data');
      expect((f2['payload'] as Map)['requestId'], 'a');
      expect((f3['payload'] as Map)['requestId'], 'b');
      expect(states, contains(RelayState.waitingPair));
      expect(states.last, RelayState.paired);

      // 用户断开后不再出站
      await relay.disconnect();
      expect(relay.sendData({'zcode_type': 'x'}), isFalse);
      await relay.dispose();
    });

    test('等待配对期间排队上限 100，配对后按序冲刷 100 条', () async {
      final sock = ScriptedSocket();
      final relay = ZcodeRelayV2Client(
        apiOrigin: 'https://relay.test',
        tokenProvider: _FakeTokenProvider(),
        socketFactory: (url) async => sock,
      );
      final connectF = relay.connect('SID-Q');
      await _frameN(sock, 1);
      sock.pushJson(
          {'type': 'auth_ack', 'device_sid': 'SID-Q', 'pair_status': 'waiting'});
      await connectF;
      for (var i = 0; i < 130; i++) {
        expect(relay.sendData({'zcode_type': 'q$i'}), isFalse);
      }
      sock.pushJson({'type': 'pair_status_ack', 'pair_status': 'matched'});
      await Future<void>.delayed(Duration.zero);
      expect(relay.state, RelayState.paired);
      await _frameN(sock, 1 + 100);
      await Future<void>.delayed(Duration.zero);
      expect(sock.sent, hasLength(1 + 100));
      final first = jsonDecode(sock.sent[1]) as Map<String, dynamic>;
      final last = jsonDecode(sock.sent.last) as Map<String, dynamic>;
      expect((first['payload'] as Map)['zcode_type'], 'q0');
      expect((last['payload'] as Map)['zcode_type'], 'q99');
      // 配对后出站立即发出
      expect(relay.sendData({'zcode_type': 'now'}), isTrue);
      await relay.dispose();
    });
  });

  group('ChannelClient：Initialize 立即登记', () {
    test('宿主 [200] 早于第一个 call 到达也能命中（旧实现懒创建 → 每个调用超时）', () async {
      final out = <Uint8List>[];
      final ch = ChannelClient(sendBody: out.add);
      ch.handleMessage(_body([200], null, false));
      expect(ch.isReady, isTrue);
      final f = ch.call(ZChannel.zcodeAgent, 'helloConversationV4', [],
          timeout: const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      expect(out, hasLength(1));
      // 请求体：value([100, 1, channel, name]) + value(arg=null)
      final r = IpcReader(out.single);
      final header = readValue(r) as List;
      expect(header.sublist(0, 4), [100, 1, ZChannel.zcodeAgent, 'helloConversationV4']);
      ch.handleMessage(_body([201, 1], {'connectionId': 'c-9'}));
      expect(await f, {'connectionId': 'c-9'});
      expect(ch.pendingCalls, 0);
      ch.dispose();
    });

    test('Initialize 在 call 之后到达：call 先挂起，收到后发出请求', () async {
      final out = <Uint8List>[];
      final ch = ChannelClient(sendBody: out.add);
      final f = ch.call(ZChannel.zcodeTask, 'listTasks', [
        {'workspacePath': 'D:/w'}
      ], timeout: const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      expect(out, isEmpty);
      ch.handleMessage(_body([200], null, false));
      await Future<void>.delayed(Duration.zero);
      expect(out, hasLength(1));
      ch.handleMessage(_body([201, 1], [
        {'taskId': 't1'}
      ]));
      expect(await f, [
        {'taskId': 't1'}
      ]);
      ch.dispose();
    });

    test('202 错误 → ChannelRpcError；205 监听失败；204 事件；dispose 使在途调用立即失败', () async {
      final out = <Uint8List>[];
      final ch = ChannelClient(sendBody: out.add);
      ch.handleMessage(_body([200], null, false));
      final bad = ch.call(ZChannel.zcodeAgent, 'nope', []);
      await Future<void>.delayed(Duration.zero); // 请求在微任务里登记后发出
      ch.handleMessage(_body([202, 1], 'fault.connection.helloRequired'));
      await expectLater(bad, throwsA(isA<ChannelRpcError>()
          .having((e) => e.message, 'message', contains('helloRequired'))));

      final events = <Object?>[];
      final cancel = ch.addEventListener(
          ZChannel.zcodeAgent, 'onDynamicConversationFrame', events.add,
          arg: {'workspacePath': 'D:/w'});
      await Future<void>.delayed(Duration.zero);
      ch.handleMessage(_body([204, 2], {'kind': 'complete'}));
      expect(events, hasLength(1));
      cancel();
      ch.handleMessage(_body([204, 2], {'kind': 'complete'}));
      expect(events, hasLength(1));

      final pending = ch.call(ZChannel.zcodeAgent, 'slow', []);
      final assertion = expectLater(pending, throwsA(isA<StateError>()));
      ch.dispose();
      await assertion;
    });
  });

  group('IPC 值编码：整数规则对齐桌面 serialize', () {
    Object? roundTrip(Object? v) {
      final b = BytesBuilder();
      writeValue(b, v);
      return readValue(IpcReader(b.toBytes()));
    }

    test('32 位整数走 Int 标签（varint 32 位补码）', () {
      final b = BytesBuilder();
      writeValue(b, 7);
      writeValue(b, -1);
      writeValue(b, 0x7FFFFFFF);
      writeValue(b, -0x80000000);
      final bytes = b.toBytes();
      expect(bytes[0], 6); // Int 标签
      expect(bytes[1], 7);
      final r = IpcReader(bytes);
      expect(readValue(r), 7);
      expect(readValue(r), -1);
      expect(readValue(r), 0x7FFFFFFF);
      expect(readValue(r), -0x80000000);
      expect(r.eof, isTrue);
      // 负数以无符号 32 位 varint 写出（桌面 (b&127)<<t 位运算语义）：-1 → ff ff ff ff 0f
      expect(bytes.sublist(2, 8), [6, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F]);
    });

    test('超出 int32 的整数（毫秒时间戳）按 JSON 承载，不截断', () {
      final ts = 1766496000123;
      final b = BytesBuilder();
      writeValue(b, ts);
      expect(b.toBytes()[0], 5); // JSON 标签
      expect(roundTrip(ts), ts);
      expect(roundTrip(12345678901), 12345678901);
      expect(roundTrip({'issuedAt': ts, 'n': 3}), {'issuedAt': ts, 'n': 3});
    });
  });

  group('topic wire 分片：宽松字段', () {
    test('不带 logicalBytes/checksum 的分片也能组装（社区可工作实现同款）', () {
      final logical = jsonEncode({
        'topic': 'conversation/s1',
        'subscriptionId': 'sub',
        'fromSeq': 1,
        'toSeq': 2,
        'payload': {'kind': 'deltas', 'deltas': []},
      });
      final bytes = utf8.encode(logical);
      final half = bytes.length ~/ 2;
      final asm = TopicWireAssembler();
      Map<String, dynamic> frag(int i, List<int> data) => {
            'wireVersion': 3,
            'kind': 'fragment',
            'topic': 'conversation/s1',
            'logicalFrameId': 'lf1',
            'fragmentIndex': i,
            'fragmentCount': 2,
            'dataBase64': base64Encode(data),
          };
      expect(asm.ingest(frag(1, bytes.sublist(half))), isNull);
      final done = asm.ingest(frag(0, bytes.sublist(0, half)));
      expect(done, isNotNull);
      expect(done!['topic'], 'conversation/s1');
      expect(done['toSeq'], 2);
    });

    test('带 logicalBytes/checksum 时照常校验；被篡改则丢弃', () {
      final logical = utf8.encode(jsonEncode({'topic': 't', 'toSeq': 9}));
      final mk = Map<String, dynamic>.from({
        'kind': 'fragment',
        'logicalFrameId': 'lf2',
        'fragmentIndex': 0,
        'fragmentCount': 1,
        'logicalBytes': logical.length,
        'checksum': {'algorithm': 'crc32', 'value': crc32Hex(Uint8List.fromList(logical))},
        'dataBase64': base64Encode(logical),
      });
      expect(TopicWireAssembler().ingest(mk)!['toSeq'], 9);
      final bad = Map<String, dynamic>.from(mk)
        ..['checksum'] = {'algorithm': 'crc32', 'value': '00000000'};
      expect(TopicWireAssembler().ingest(bad), isNull);
    });
  });

  group('workspaceKey / 命令 envelope', () {
    test('workspaceKey = identity?.trim() || path（列表项无 workspaceKey 字段）', () {
      expect(zcodeWorkspaceKey({'workspacePath': 'D:\\a', 'workspaceIdentity': ' id-1 '}),
          'id-1');
      expect(zcodeWorkspaceKey({'workspacePath': 'D:\\a', 'workspaceIdentity': '  '}),
          'D:\\a');
      expect(zcodeWorkspaceKey({'workspacePath': '', 'workspaceKey': 'k'}), 'k');
      expect(zcodeWorkspaceKey({}), '');
    });

    test('命令 envelope 不携带 workspace（宿主用 scope 注入）；createSession sessionId=null', () {
      final e = buildCommand(
        commandId: 'cmd-9',
        clientId: 'sk-1',
        sessionId: null,
        type: V4Commands.createSession,
        payload: V4Commands.createSessionPayload(workspaceId: 'w', text: 'hi'),
      );
      expect(e.containsKey('workspace'), isFalse);
      expect(e['sessionId'], isNull);
      expect(e.keys.toSet(), {
        'inputOrigin',
        'commandId',
        'clientId',
        'sessionId',
        'type',
        'payload',
        'issuedAt',
      });
    });
  });
}
