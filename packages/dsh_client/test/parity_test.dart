import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// 断言客户端发出的信封：method 与 payload.args 必须与引擎 typert schema 逐键一致。
Map<String, dynamic> captured = {};
late Object? reply;

MockClient envelopeClient() => MockClient((req) async {
      captured = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
      return http.Response.bytes(
        utf8.encode(jsonEncode({
          'type': 'server-response',
          'rpcId': captured['rpcId'],
          'result': {'ok': true, 'value': reply},
        })),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

DshClient mk(http.Client c) => DshClient(
      config: DshClientConfig(baseUrl: Uri.parse('http://100.102.28.66:3081')),
      httpClient: c,
    );

Map<String, dynamic> argsOf(String method) {
  expect(captured['type'], 'client-request');
  expect(captured['method'], method);
  return (captured['payload'] as Map<String, dynamic>)['args'] as Map<String, dynamic>;
}

void main() {
  group('DshParityApi · 参数形状（typert schema 源码级）', () {
    test('session/modelCatalog 无参', () async {
      reply = {'default': {'provider': 'deepseek', 'model': 'v4'}, 'routableProviders': [], 'groups': [], 'failures': []};
      final c = mk(envelopeClient());
      await c.modelCatalogOf();
      expect(argsOf('session/modelCatalog'), isEmpty);
    });

    test('userQuestions/answer = callId + answer.answers', () async {
      reply = true;
      final c = mk(envelopeClient());
      final ok = await c.answerUserQuestions('call-1', [
        {'id': 'q1', 'selected': ['是'], 'custom': '补充'},
      ]);
      expect(ok, isTrue);
      final a = argsOf('userQuestions/answer');
      expect(a['callId'], 'call-1');
      expect(a['answer'], {
        'answers': [
          {'id': 'q1', 'selected': ['是'], 'custom': '补充'}
        ]
      });
    });

    test('session/page = request{address,throughSeq,beforeSeq?,maxMessages}', () async {
      reply = {
        'records': [
          {
            'type': 'event',
            'event': {'type': 'user/message', 'seq': 9, 'time': 1, 'data': {'content': []}}
          },
          'junk',
        ],
        'hasMore': true,
      };
      final c = mk(envelopeClient());
      final r = await c.historyEvents('s1', throughSeq: 19064, beforeSeq: 400, maxMessages: 30);
      final a = argsOf('session/page')['request'] as Map<String, dynamic>;
      expect(a['address'], {'kind': 'session', 'sessionId': 's1'});
      expect(a['throughSeq'], 19064);
      expect(a['beforeSeq'], 400);
      expect(a['maxMessages'], 30);
      expect(r.events.single['seq'], 9);
      expect(r.hasMore, isTrue);
    });

    test('session/updateQueue 三种 action', () async {
      reply = {'accepted': true};
      final c = mk(envelopeClient());
      await c.updateQueue('s', 'i1', editContent: [
        {'type': 'text', 'text': '改'}
      ]);
      expect(argsOf('session/updateQueue')['request'], {
        'sessionId': 's',
        'itemId': 'i1',
        'action': {
          'kind': 'edit',
          'content': [
            {'type': 'text', 'text': '改'}
          ]
        }
      });
      await c.updateQueue('s', 'i1', remove: true);
      expect((argsOf('session/updateQueue')['request'] as Map)['action'], {'kind': 'remove'});
      await c.updateQueue('s', 'i1', steer: true);
      expect((argsOf('session/updateQueue')['request'] as Map)['action'], {'kind': 'steer'});
    });

    test('messageFeedback/put 必带 ifVersion', () async {
      reply = {};
      final c = mk(envelopeClient());
      await c.putMessageFeedback('s', 'm', positive: false, note: '不好', version: 'v3');
      expect(argsOf('messageFeedback/put')['request'], {
        'sessionId': 's',
        'messageId': 'm',
        'rating': 'negative',
        'ifVersion': 'v3',
        'note': '不好',
      });
    });

    test('account/getBalance 带 client 身份对象', () async {
      reply = {'status': 'ready', 'value': [], 'bonusWallets': []};
      final c = mk(envelopeClient());
      await c.accountBalance();
      final client = argsOf('account/getBalance')['client'] as Map<String, dynamic>;
      expect(client['version'], isNotNull);
      expect(client['locale'], 'zh-CN');
      expect(client['timezoneOffsetSeconds'], 28800);
    });

    test('terminal/shells、workspace/create、directoryPicker/list、workspaceFiles/read', () async {
      reply = [];
      final c = mk(envelopeClient());
      await c.terminalShells();
      expect(argsOf('terminal/shells'), isEmpty);
      reply = {'workspace': {}, 'created': true};
      await c.createWorkspace('D:\\VCP');
      expect(argsOf('workspace/create'), {
        'request': {'path': 'D:\\VCP'}
      });
      reply = {'entries': []};
      await c.listDirectory('D:\\');
      expect(argsOf('directoryPicker/list'), {'path': 'D:\\'});
      reply = {'text': 'hi'};
      await c.readWorkspaceFile('a.txt', offset: 10, limit: 20);
      expect(argsOf('workspaceFiles/read'), {
        'path': 'a.txt',
        'range': {'offset': 10, 'limit': 20}
      });
    });

    test('job/kill / schedule/delete / subagents/prompt', () async {
      reply = {};
      final c = mk(envelopeClient());
      await c.killJob('s', 'j');
      expect(argsOf('job/kill')['request'], {'sessionId': 's', 'jobId': 'j'});
      await c.scheduleDelete('s', 't');
      expect(argsOf('schedule/delete')['request'], {'id': 't', 'sessionId': 's'});
      reply = {'messageId': 'm1'};
      final mid = await c.subagentPrompt('p', 'c', content: [
        {'type': 'text', 'text': '继续'}
      ], steer: true);
      expect(mid, 'm1');
      final r = argsOf('subagents/prompt')['request'] as Map<String, dynamic>;
      expect(r['mode'], 'continuable');
      expect(r['delivery'], 'steer');
      expect(r['parentSessionId'], 'p');
      expect(r['childSessionId'], 'c');
    });

    test('speech/transcribe = request{audioBase64…}（规范 WAV）', () async {
      reply = {'text': '你好', 'audioSeconds': 1.2, 'inferenceSeconds': 0.4};
      final c = mk(envelopeClient());
      final r = await c.speechTranscribe(Uint8List.fromList([1, 2, 3]), language: 'zh');
      expect(r['text'], '你好');
      final a = argsOf('speech/transcribe')['request'] as Map<String, dynamic>;
      expect(a['audioBase64'], base64Encode([1, 2, 3]));
      expect(a['language'], 'zh');
      expect(a.containsKey('providerId'), isFalse);
    });

    test('上传双路由：binary 200 → receiptId；fileBlock 引用', () async {
      final c = mk(MockClient((req) async {
        if (req.url.path == '/api/session/uploadFileBinary') {
          // 引擎 client.js upload() 同款：query 带 sessionId(+name)，octet-stream 原始字节。
          expect(req.url.queryParameters['sessionId'], 's1');
          expect(req.url.queryParameters['name'], 'a.txt');
          expect(req.headers['content-type'], 'application/octet-stream');
          expect(req.bodyBytes, [9]);
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'ok': true,
              'value': {
                'receiptId': 'rc-1',
                'file': {'attachmentId': 'att-1', 'name': 'a.txt', 'bytes': 1},
              },
            })),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        fail('binary 200 时不应回退内联 fileUploads/upload');
      }));
      final r = await c.uploadFile(Uint8List.fromList([9]),
          sessionId: 's1', name: 'a.txt');
      expect(r['receiptId'], 'rc-1');
      expect(DshParityApi.fileBlock('rc-1'), {'type': 'file', 'receiptId': 'rc-1'});
    });

    test('上传回退：binary 404 → fileUploads/upload 内联（args 必带 agentId）', () async {
      Map<String, dynamic>? rpcBody;
      final c = mk(MockClient((req) async {
        if (req.url.path == '/api/session/uploadFileBinary') {
          return http.Response('not found', 404);
        }
        rpcBody = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'type': 'server-response',
            'rpcId': rpcBody!['rpcId'],
            'result': {
              'ok': true,
              'value': {
                'receiptId': 'rc-2',
                'file': {'attachmentId': 'a2', 'name': 'b.bin', 'bytes': 1},
              },
            },
          })),
          200,
        );
      }));
      final r = await c.uploadFile(Uint8List.fromList([9]),
          sessionId: 's1', name: 'b.bin');
      expect(r['receiptId'], 'rc-2');
      // 网关 assertExactArguments 强校验 lookup 参数（typert schema 不列）——
      // 缺 agentId 即 gateway/arguments-invalid（复测 #16 根因）。
      final a =
          (rpcBody!['payload'] as Map<String, dynamic>)['args'] as Map<String, dynamic>;
      expect(a['agentId'], 's1');
      expect((a['request'] as Map)['data'], base64Encode([9]));
      expect((a['request'] as Map)['name'], 'b.bin');
    });

    test('复测 #12 活体实证：commands/execute 必带 agentId（网关校验缺失即拒）', () async {
      reply = {'commandId': 'cmd-1', 'result': {'kind': 'success', 'text': 'preset read-only'}};
      final c = mk(envelopeClient());
      final out = await c.commandsExecute('/permission read-only', agentId: 'session-x');
      expect(out, contains('read-only'));
      final a = argsOf('commands/execute');
      expect(a['agentId'], 'session-x');
      expect(a['line'], '/permission read-only');
      expect(a['submittedAttachments'], isEmpty);
    });

    test('业务失败（ok:false）抛 DshRpcException 并带错误码', () async {
      final c = mk(MockClient((req) async {
        final body = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'type': 'server-response',
            'rpcId': body['rpcId'],
            'result': {'ok': false, 'error': {'code': 'session/model-unavailable', 'message': 'nope'}}
          })),
          200,
        );
      }));
      await expectLater(
        c.selectModel('s', provider: 'p', model: 'm'),
        throwsA(isA<DshRpcException>()
            .having((e) => e.code, 'code', 'session/model-unavailable')
            .having((e) => e.message, 'message', 'nope')),
      );
    });
  });

  group('buildTranscript · 会话日志 → 转录', () {
    final events = [
      {
        'type': 'request/header',
        'seq': 1,
        'time': 1,
        'data': {'header': {'id': 's1'}}
      },
      {
        'type': 'user/message',
        'seq': 2,
        'time': 2,
        'data': {
          'content': [
            {'type': 'text', 'text': '帮我看看'},
            {'type': 'image', 'mediaType': 'image/png', 'data': 'AAAA', 'name': 'shot.png'}
          ],
          'source': {'kind': 'user', 'role': 'user', 'id': 'src-1'},
          'id': 'um-1',
        }
      },
      {'type': 'turn/start', 'seq': 3, 'time': 3, 'data': {'turn': 1}},
      {
        'type': 'assistant/message',
        'seq': 4,
        'time': 4,
        'data': {
          'turn': 1,
          'step': 1,
          'message': {
            'role': 'assistant',
            'content': [
              {'type': 'reasoning', 'text': '先列目录'},
              {'type': 'text', 'text': '我先看看目录。'},
              {
                'type': 'tool-call',
                'id': 'call-1',
                'name': 'bash',
                'arguments': '{"cmd":"ls"}'
              }
            ],
            'source': {'kind': 'provider', 'provider': 'deepseek', 'model': 'deepseek-v4'},
            'id': 'am-1',
          },
          'usage': {'inputTokens': 120, 'outputTokens': 30, 'totalTokens': 150},
        }
      },
      {
        'type': 'tool/result',
        'seq': 5,
        'time': 5,
        'data': {
          'turn': 1,
          'step': 1,
          'message': {
            'role': 'tool',
            'source': {'callId': 'call-1'},
            'toolCallId': 'call-1',
            'content': [
              {'type': 'text', 'text': 'a.txt\nb.txt'}
            ],
            'isError': false,
          },
        }
      },
      {'type': 'job/registered', 'seq': 6, 'time': 6, 'data': {'jobId': 'job-1', 'kind': 'bash', 'label': 'npm run build'}},
      {
        'type': 'job/settled',
        'seq': 7,
        'time': 7,
        'data': {'jobId': 'job-1', 'status': 'completed', 'detail': 'exit code: 0'}
      },
      {'type': 'llm/retry', 'seq': 8, 'time': 8, 'data': {'retry': 2, 'maxRetries': 5}},
      {'type': 'turn/end', 'seq': 9, 'time': 9, 'data': {'turn': 1, 'reason': {'kind': 'completed'}}},
      {'type': 'session/title', 'seq': 10, 'time': 10, 'data': {'title': '看看目录'}},
      {'type': 'model/selection', 'seq': 11, 'time': 11, 'data': {'provider': 'deepseek', 'model': 'deepseek-v4'}},
      {'type': 'something/new', 'seq': 12, 'time': 12, 'data': {'x': 1}},
    ];

    test('用户消息：文本 + 附件分离', () {
      final t = buildTranscript(events.map(DshLogEvent.fromMap).toList().reversed);
      final items = t.items;
      final u = items.whereType<DshUserMessage>().single;
      expect(u.seq, 2);
      expect(u.text, '帮我看看');
      expect(u.attachments.single['name'], 'shot.png');
      expect(u.id, 'um-1');
    });

    test('助手消息：正文/推理分列，带 usage 与模型', () {
      final t = buildTranscript(events.map(DshLogEvent.fromMap));
      final a = t.items.whereType<DshAssistantMessage>().single;
      expect(a.text, '我先看看目录。');
      expect(a.reasoning, '先列目录');
      expect(a.model, 'deepseek-v4');
      expect(a.usage['totalTokens'], 150);
      expect(a.messageId, 'am-1');
    });

    test('工具：tool-call 块建卡，tool/result 回填并置 done', () {
      final t = buildTranscript(events.map(DshLogEvent.fromMap));
      final tool = t.items.whereType<DshToolActivity>().single;
      expect(tool.callId, 'call-1');
      expect(tool.name, 'bash');
      expect(tool.arguments, '{"cmd":"ls"}');
      expect(tool.result, 'a.txt\nb.txt');
      expect(tool.status, DshToolStatus.done);
      expect(tool.isError, isFalse);
    });

    test('tool/result 先到（缺卡）时补建占位卡', () {
      final t = buildTranscript([
        DshLogEvent.fromMap({
          'type': 'tool/result',
          'seq': 3,
          'time': 3,
          'data': {
            'message': {'toolCallId': 'c-late', 'content': [{'type': 'text', 'text': 'boom'}], 'isError': true}
          }
        })
      ]);
      final tool = t.items.whereType<DshToolActivity>().single;
      expect(tool.status, DshToolStatus.error);
      expect(tool.result, 'boom');
    });

    test('后台任务：registered 建条，settled 原位更新', () {
      final t = buildTranscript(events.map(DshLogEvent.fromMap));
      final jobs = t.items.whereType<DshJobNote>().toList();
      expect(jobs, hasLength(1));
      expect(jobs.single.status, 'completed');
      expect(jobs.single.detail, 'exit code: 0');
      expect(jobs.single.seq, 6);
    });

    test('标记：turn 边界 / 重试 / 压缩；标题与模型落在转录顶层', () {
      final t = buildTranscript(events.map(DshLogEvent.fromMap));
      final kinds = t.items.whereType<DshMarker>().map((m) => m.kind).toList();
      expect(kinds, containsAll([DshMarkerKind.turnStart, DshMarkerKind.turnEnd, DshMarkerKind.retry, DshMarkerKind.title, DshMarkerKind.model]));
      expect(t.title, '看看目录');
      expect(t.model, 'deepseek-v4');
      final retry = t.items.whereType<DshMarker>().firstWhere((m) => m.kind == DshMarkerKind.retry);
      expect(retry.label, '重试 2/5');
    });

    test('未知事件类型不丢弃，进 unknown', () {
      final t = buildTranscript(events.map(DshLogEvent.fromMap));
      expect(t.unknown, ['something/new']);
      expect(t.visible.whereType<DshMarker>(), isEmpty, reason: '正文流不含 turn/title 标记');
    });

    test('乱序输入按 seq 归并', () {
      final t = buildTranscript([
        DshLogEvent.fromMap(events[3]),
        DshLogEvent.fromMap(events[1]),
      ]);
      expect(t.items.first, isA<DshUserMessage>());
      expect(t.items.last, isA<DshAssistantMessage>());
    });
  });
}

