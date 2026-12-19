import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:zcode_client/zcode_client.dart';

void main() {
  group('CRC32（rpc-frame checksum）', () {
    test('已知向量', () {
      // IEEE CRC32 标准向量："123456789" → CBF43926
      final b = Uint8List.fromList(utf8.encode('123456789'));
      expect(crc32Hex(b), 'cbf43926');
      expect(crc32(b), 0xCBF43926);
    });

    test('空输入 → 0', () {
      expect(crc32Hex(Uint8List(0)), '00000000');
    });
  });

  group('rpc-frame 编码/重组（Layer 2）', () {
    test('小消息：单片 → 组装 → CRC 通过 → ack', () {
      final payload = Uint8List.fromList(utf8.encode('hello conversation'));
      final enc = RpcFrameEncoder(bridgeSessionId: 'bs-test-1');
      final frames = enc.encode(OutgoingRpcMessage(payload, 1));
      expect(frames, hasLength(1));
      final f = frames.single;
      expect(f['zcode_type'], 'rpc-frame');
      expect(f['messageSeq'], 1);
      expect(f['fragmentIndex'], 0);
      expect(f['fragmentCount'], 1);
      expect(f['messageBytes'], payload.length);
      expect((f['checksum'] as Map)['algorithm'], 'crc32');
      expect((f['checksum'] as Map)['value'], crc32Hex(payload));

      final asm = RpcFrameAssembler();
      Uint8List? done;
      int? doneSeq;
      asm.onComplete = (b, s) {
        done = b;
        doneSeq = s;
      };
      final ack = asm.ingest(f);
      expect(ack, 1); // 必须 ack
      expect(utf8.decode(done!), 'hello conversation');
      expect(doneSeq, 1);
      expect(enc.ackFrame(1)['ackMessageSeq'], 1);
    });

    test('大消息：多片 → 乱序喂入 → 组装成功', () {
      final payload = Uint8List.fromList(
          List.generate(512 * 1024 * 2 + 777, (i) => i & 0xFF)); // ~1MB+
      final enc = RpcFrameEncoder(bridgeSessionId: 'bs-2');
      final frames = enc.encode(OutgoingRpcMessage(payload, 7));
      expect(frames.length, greaterThanOrEqualTo(3));

      final asm = RpcFrameAssembler();
      Uint8List? done;
      asm.onComplete = (b, _) => done = b;
      // 乱序：倒序喂入
      var acked = 0;
      for (final f in frames.reversed) {
        final ack = asm.ingest(f);
        if (ack != null) acked = ack;
      }
      expect(acked, 7);
      expect(done, isNotNull);
      expect(done!.length, payload.length);
      var same = true;
      for (var i = 0; i < payload.length; i++) {
        if (done![i] != payload[i]) {
          same = false;
          break;
        }
      }
      expect(same, isTrue);
    });

    test('超 16MB 抛错；超 64 片抛错', () {
      final enc = RpcFrameEncoder();
      final big = Uint8List(16 * 1024 * 1024 + 1);
      expect(() => enc.encode(OutgoingRpcMessage(big, 1)), throwsRpcFrameError);
      // 64 片 × 512KB = 32MB > 16MB → 16MB 边界内不可能超 64 片（512KB×64=32MB），
      // 直接构造 64+ 片场景：33MB 消息同时触发两个上限，先报 messageBytes
      final huge = Uint8List(33 * 1024 * 1024);
      expect(() => enc.encode(OutgoingRpcMessage(huge, 2)), throwsRpcFrameError);
    });

    test('CRC 不匹配抛错', () {
      final payload = Uint8List.fromList(utf8.encode('original'));
      final enc = RpcFrameEncoder();
      final f = enc.encode(OutgoingRpcMessage(payload, 3)).single;
      final tampered = Map<String, dynamic>.from(f)
        ..['dataBase64'] = base64Encode(utf8.encode('tampered'));
      final asm = RpcFrameAssembler();
      expect(() => asm.ingest(tampered), throwsRpcFrameError);
    });

    test('bridgeSessionId 形状校验', () {
      expect(isValidBridgeSessionId('bs.abc_XY~-1'), isTrue);
      expect(isValidBridgeSessionId(''), isFalse);
      expect(isValidBridgeSessionId('bad space'), isFalse);
      expect(isValidBridgeSessionId('a' * 257), isFalse);
    });
  });

  group('IPC 编解码（Layer 3）', () {
    test('值编解码经 eventFire 帧端到端往返', () {
      final raw = Uint8List.fromList([0x01, 0x02, 0x03]);
      final inner = BytesBuilder();
      writeValue(inner, 'ch');
      writeValue(inner, 'ev');
      writeValue(inner, '字符串');
      writeValue(inner, 123);
      writeValue(inner, null);
      writeValue(inner, {'k': 'v', 'n': 5});
      writeValue(inner, [1, 'two', null]);
      writeValue(inner, raw);
      final frameBytes = BytesBuilder()
        ..addByte(IpcMsg.eventFire)
        ..add(inner.toBytes());
      final f = decodeFrame(frameBytes.toBytes()) as IpcEventFireFrame;
      expect(f.args, hasLength(6));
      expect(f.args[0], '字符串');
      expect(f.args[1], 123);
      expect(f.args[2], isNull);
      expect(f.args[3], {'k': 'v', 'n': 5});
      expect(f.args[4], [1, 'two', null]);
      expect(f.args[5], raw);
    });

    test('request 帧首字节与 promiseId varint', () {
      final bytes = encodeRequest(
          promiseId: 42,
          channel: IpcChannels.zcodeTask,
          method: 'sendConversationCommandV4',
          args: [
            'workspace-1',
            {'commandId': 'cmd-1', 'type': 'sendText'},
          ]);
      expect(bytes.first, IpcMsg.request);
      expect(bytes.length, greaterThan(10));
    });

    test('eventFire 帧解码', () {
      final inner = BytesBuilder();
      writeValue(inner, IpcChannels.zcodeSession);
      writeValue(inner, 'onConversationEventV4');
      writeValue(inner, {
        'topic': 'conversation/x',
        'frame': {'kind': 'complete'},
      });
      final frameBytes = BytesBuilder()
        ..addByte(IpcMsg.eventFire)
        ..add(inner.toBytes());
      final f = decodeFrame(frameBytes.toBytes());
      expect(f, isA<IpcEventFireFrame>());
      final ev = f as IpcEventFireFrame;
      expect(ev.channel, IpcChannels.zcodeSession);
      expect(ev.eventName, 'onConversationEventV4');
      expect((ev.args.single as Map)['topic'], 'conversation/x');
    });

    test('success/error 帧解码', () {
      final ok = BytesBuilder();
      ok.addByte(IpcMsg.success);
      ok.addByte(9); // promiseId：裸 varint（不带类型标签）
      writeValue(ok, 'result-value');
      final s = decodeFrame(ok.toBytes()) as IpcSuccessFrame;
      expect(s.promiseId, 9);
      expect(s.value, 'result-value');

      final err = BytesBuilder();
      err.addByte(IpcMsg.error);
      err.addByte(3); // promiseId varint 3
      writeValue(err, 'boom');
      final e = decodeFrame(err.toBytes()) as IpcErrorFrame;
      expect(e.promiseId, 3);
      expect(e.message, 'boom');
    });

    test('未知类型 → unknown 帧不崩溃', () {
      final f = decodeFrame(Uint8List.fromList([0xFE, 0x01]));
      expect(f, isA<IpcUnknownFrame>());
    });
  });

  group('OAuth 登录（Layer 0）', () {
    test('authorize URL 构造（bundle 同款参数）', () {
      final u = ZcodeOAuth.buildAuthorizeUrl(state: 'st-123');
      expect(u.toString(),
          startsWith('https://chat.z.ai/api/oauth/authorize?'));
      expect(u.queryParameters['redirect_uri'],
          'https://zcode.z.ai/web-remote/callback');
      expect(u.queryParameters['response_type'], 'code');
      expect(u.queryParameters['client_id'], 'client_P8X5CMWmlaRO9gyO-KSqtg');
      expect(u.queryParameters['state'], 'st-123');
    });

    test('回调解析：code 优先 / authCode 兜底 / 缺 state 拒绝', () {
      final c = ZcodeOAuth.parseCallbackUri(
          'https://zcode.z.ai/web-remote/callback?state=s1&code=c1');
      expect(c!.code, 'c1');
      expect(c.state, 's1');
      final c2 = ZcodeOAuth.parseCallbackUri(
          'https://zcode.z.ai/web-remote/callback?state=s2&authCode=a2');
      expect(c2!.code, 'a2');
      expect(ZcodeOAuth.parseCallbackUri(
          'https://zcode.z.ai/web-remote/callback?code=x'), isNull);
      final c3 = ZcodeOAuth.parseCallbackUri(
          'https://zcode.z.ai/web-remote/callback?state=s3&error=access_denied');
      expect(c3!.error, 'access_denied');
    });

    test('token 交换：成功形状（官方 M0t 投影）', () async {
      final client = ZcodeOAuthClient(
        fetcher: (url, body, timeout) async {
          expect(body['provider'], 'zai');
          expect(body['code'], 'good-code');
          expect(body['redirect_uri'],
              'https://zcode.z.ai/web-remote/callback');
          return {
            'code': 0,
            'data': {
              'token': 'jwt-token-abc',
              'zai': {'access_token': 'at-1'},
              'user': {'id': 'u1', 'username': 'sho', 'displayName': '守岸人'},
              'expires_in': 3600,
            },
          };
        },
      );
      final t = await client.exchangeToken(code: 'good-code', state: 's');
      expect(t.zcodeJwtToken, 'jwt-token-abc');
      expect(t.accessToken, 'at-1');
      expect(t.displayName, '守岸人');
      expect(t.expiresAt, isNotNull);
    });

    test('token 交换：业务错误码透传（实测 3016 形状）', () async {
      final client = ZcodeOAuthClient(
        fetcher: (url, body, timeout) async {
          return {
            'code': 3016,
            'msg': 'oauth authorization code is invalid or expired',
            'logid': 'x',
          };
        },
      );
      await expectLater(
        client.exchangeToken(code: 'bad', state: 's'),
        throwsA(isA<ZcodeOAuthException>()
            .having((e) => e.code, 'code', 3016)
            .having((e) => e.message, 'msg', contains('invalid'))),
      );
    });
  });

  group('V2 配对 URL（回归）', () {
    test('真实 need/zcodeurl.txt 形态解析', () {
      final p = tryParsePairUrl(
          'https://zcode.z.ai/remote/v4?sid=d_RcqmUaWfrLenv7AvXGg5yP'
          '&mid=6e9bab24-c4ec-48a1-abc9-b4f03a41e80b'
          '&name=%E6%A1%A5%E6%B4%9E%E5%BA%95%E4%B8%8B%E7%9B%96%E5%B0%8F%E8%A2%AB'
          '&app_version=4.2.1');
      expect(p, isNotNull);
      expect(p!.isV2, isTrue);
      expect(p.sid, 'd_RcqmUaWfrLenv7AvXGg5yP');
      expect(p.mid, '6e9bab24-c4ec-48a1-abc9-b4f03a41e80b');
      expect(p.appVersion, '4.2.1');
    });
  });
}

Matcher get throwsRpcFrameError => throwsA(isA<RpcFrameError>());
