import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:zcode_client/zcode_client.dart';

void main() {
  group('clientHello（§2.1）', () {
    test('mobileApp + protocolVersion 3 + 桌面协议版本号（复测 #10）', () {
      final h = buildClientHello(clientId: 'sk-client-1');
      expect(h['kind'], 'clientHello');
      expect(h['protocolVersion'], 3);
      expect(h['clientKind'], 'mobileApp');
      expect(h['clientId'], 'sk-client-1');
      // appVersion = 桌面 Conversation 协议能力版本 —— unknown/0.x 会被
      // 能力协商禁用 sessions-index（社区实现教训）
      expect(h['appVersion'], '3.6.5');
      expect((h['capabilities'] as Map)['workspaceHookReviewUi'], true);
    });

    test('v4Scope：identity?.trim() ?? path；workspaceKey 不进 scope', () {
      expect(v4Scope({'workspaceIdentity': ' ws-1 ', 'workspacePath': 'D:/x', 'workspaceKey': 'k'}),
          {'workspaceIdentity': 'ws-1', 'workspacePath': 'D:/x'});
      expect(v4Scope({'workspacePath': 'D:/x', 'workspaceKey': 'k'}),
          {'workspacePath': 'D:/x'});
      expect(sessionsIndexTopic({'workspaceIdentity': 'ws-1'}), 'sessions-index/ws-1');
      expect(sessionsIndexTopic({'workspacePath': 'D:/x'}), 'sessions-index/D:/x');
    });

    test('hello 应答解析（§2.2 实际返回形状）', () {
      final hello = {
        'kind': 'hello',
        'protocolVersion': 3,
        'connectionId': 'conn-1',
        'clientMode': 'web-remote-replayable',
        'deliveryProfile': 'replayable',
        'serverTime': 1797696000000,
        'capabilities': {'nativeDialogs': true, 'binaryFrames': false},
        'auth': {},
      };
      expect(hello['protocolVersion'], 3);
      expect(hello['clientMode'], 'web-remote-replayable');
    });
  });

  group('订阅参数（§4）', () {
    test('conversation/subscribe topic 命名', () {
      final p = buildConversationSubscribe(
        sessionId: 'sess-abc',
        workspace: v4Workspace(workspaceKey: 'wk-1', workspacePath: '/p'),
      );
      expect(p['topic'], 'conversation/sess-abc');
      expect(p['clientMode'], 'web-remote-replayable');
      expect((p['workspace'] as Map)['workspaceKey'], 'wk-1');
    });

    test('sessions-index topic 用 workspaceIdentity 兜底 workspaceKey', () {
      final p = buildSessionsIndexSubscribe(
          workspace: v4Workspace(workspaceKey: 'wk-1', workspaceIdentity: 'ident-9'));
      expect(p['topic'], 'sessions-index/ident-9');
      final p2 = buildSessionsIndexSubscribe(
          workspace: v4Workspace(workspaceKey: 'wk-2'));
      expect(p2['topic'], 'sessions-index/wk-2');
    });

    test('resync 带 base + forceSnapshot', () {
      final p = buildConversationResync(
        topic: 'conversation/x',
        subscriptionId: 'sub-1',
        base: (logEpoch: 'le1', seq: 42),
      );
      expect((p['base'] as Map)['seq'], 42);
      expect(p['forceSnapshot'], true);
    });
  });

  group('命令（§9）', () {
    test('envelope：inputOrigin=mobile + issuedAt', () {
      final e = buildCommand(
        commandId: 'cmd-1',
        clientId: 'sk-1',
        sessionId: null,
        type: 'sendText',
        payload: V4Commands.sendTextPayload('hi'),
      );
      expect(e['inputOrigin'], 'mobile');
      expect(e['sessionId'], isNull);
      expect(e['type'], 'sendText');
      expect((e['payload'] as Map)['requestedDelivery'], 'startNow');
      expect(e['issuedAt'], greaterThan(0));
    });

    test('resolveInteraction payload 互斥字段', () {
      final p = V4Commands.resolveInteractionPayload('i1', optionId: 'allow');
      expect((p['answer'] as Map)['optionId'], 'allow');
      final p2 = V4Commands.resolveInteractionPayload('i2', freeText: '好的');
      expect((p2['answer'] as Map)['freeText'], '好的');
    });

    test('switchModelConfig 三字段必填', () {
      final p = V4Commands.switchModelConfigPayload(
          provider: 'glm', model: 'glm-5.3', thought: 'high');
      expect(p, {'provider': 'glm', 'model': 'glm-5.3', 'thought': 'high'});
    });

    test('CAS：stale 用 revisionAtDecision 回填重试 ≤4 次', () async {
      var attempts = 0;
      final sender = V4CasSender(
        send: (envelope) async {
          attempts++;
          if (attempts < 3) {
            return V4CommandAck({
              'commandId': envelope['commandId'],
              'status': 'stale',
              'revisionAtDecision': attempts * 10,
            });
          }
          return V4CommandAck({
            'commandId': envelope['commandId'],
            'status': 'accepted',
            'revisionAtDecision': 30,
          });
        },
        currentRevision: 0,
      );
      final ack = await sender.run(
          commandId: 'c1', clientId: 'x', sessionId: 's',
          type: 'switchModelConfig', payload: {});
      expect(ack.ok, isTrue);
      expect(attempts, 3);
      expect(sender.currentRevision, 30);
    });

    test('CAS：连续 stale 返回最后一次 ack（不抛死）', () async {
      final sender = V4CasSender(
        send: (envelope) async => V4CommandAck({
          'commandId': envelope['commandId'],
          'status': 'stale',
          'revisionAtDecision': 7,
        }),
        maxAttempts: 2,
      );
      final ack = await sender.run(
          commandId: 'c2', clientId: 'x', sessionId: 's',
          type: 'stop', payload: V4Commands.stopPayload);
      expect(ack.stale, isTrue);
      expect(ack.revisionAtDecision, 7);
    });

    test('duplicate/noop 算成功（§20 陷阱）', () {
      expect(V4CommandAck({'status': 'duplicate'}).ok, isTrue);
      expect(V4CommandAck({'status': 'noop'}).ok, isTrue);
      expect(V4CommandAck({'status': 'rejected'}).ok, isFalse);
    });
  });

  group('附件三段式（复测 #15 项 1b；§14）', () {
    test('chunk 切分：384KB 原始字节、0 字节 ⇔ 0 片、超限 64 片判定', () {
      expect(V4Attachment.chunkBytes, 384 * 1024);
      expect(V4Attachment.chunksFor(0), 0);
      expect(V4Attachment.chunksFor(1), 1);
      expect(V4Attachment.chunksFor(384 * 1024), 1);
      expect(V4Attachment.chunksFor(384 * 1024 + 1), 2);
      expect(V4Attachment.chunksFor(20 * 1024 * 1024), 54); // ceil(20MB/384KB)=54 ≤64
      expect(V4Attachment.maxChunks, 64);
      expect(V4Attachment.isValidUploadId('up-abc_123:ok'), isTrue);
      expect(V4Attachment.isValidUploadId('-bad'), isFalse); // 首字符必须字母数字
      expect(V4Attachment.isValidUploadId(''), isFalse);
    });

    test('attachmentRef：cc strict 形状（多余字段会让桌面 zod 拒收）', () {
      final r = V4Commands.attachmentRef(
          ref: 'att-1', fileName: '报告.pdf', mime: 'application/pdf', bytes: 1024);
      expect(r.keys.toSet(), {'ref', 'fileName', 'mime', 'bytes'});
    });

    test('attachmentBegin：scope+sessionId+元数据+0 片约定', () {
      final p = V4Commands.attachmentBegin(
        scope: {'workspacePath': '/w', 'workspaceIdentity': 'id-1'},
        sessionId: 'sess-9',
        uploadId: 'up-1',
        fileName: 'a.png',
        mime: 'image/png',
        totalBytes: 0,
        checksum: 'sha256:' + '0' * 64,
      );
      expect(p['sessionId'], 'sess-9');
      expect(p['uploadId'], 'up-1');
      expect(p['totalChunks'], 0); // totalBytes===0 ⇔ totalChunks===0（superRefine）
      expect(p['checksum'], startsWith('sha256:'));
      expect(p.containsKey('workspaceIdentity'), isTrue);
    });

    test('sendText/createSession 携带附件引用', () {
      final refs = [
        V4Commands.attachmentRef(ref: 'r1', fileName: 'a.png', mime: 'image/png', bytes: 10),
      ];
      final s = V4Commands.sendTextPayload('看这个', attachments: refs);
      expect((s['attachments'] as List).first, refs.first);
      final c = V4Commands.createSessionPayload(
          workspaceId: 'wk', text: '开', attachments: refs);
      final fi = c['firstInput'] as Map;
      expect(fi['text'], '开');
      expect((fi['attachments'] as List).first, refs.first);
      // 无附件时不带键（schema optional）
      expect(V4Commands.sendTextPayload('x').containsKey('attachments'), isFalse);
    });
  });

  group('workspace-config 订阅（复测 #15 项 2：斜杠命令）', () {
    test('topic = workspace-config/<identity ?? path>（§4.5）', () {
      final p = V4Commands.buildWorkspaceConfigSubscribe(
          workspace: {'workspaceKey': 'ignored', 'workspaceIdentity': 'ident-3'});
      expect(p['topic'], 'workspace-config/ident-3');
      final p2 = V4Commands.buildWorkspaceConfigSubscribe(
          workspace: {'workspaceKey': 'k', 'workspacePath': 'D:/x'});
      expect(p2['topic'], 'workspace-config/D:/x');
    });
  });

  group('wire 帧组装（§5.2 complete/fragment）', () {
    TopicWireAssembler makeAssembler(List<Map<String, dynamic>> frames,
        {int fragmentCount = 3}) {
      // 构造一个 3 片 topic 帧
      final topicFrame = {
        'topic': 'conversation/s1',
        'subscriptionId': 'sub-1',
        'fromSeq': 1,
        'toSeq': 1,
        'sentAt': 0,
        'payload': {
          'kind': 'deltas',
          'deltas': [
            {
              'op': 'row.appended',
              'row': {
                'rowId': 5,
                'turnId': 't1',
                'kind': 'assistantText',
                'text': '完整消息',
                'state': 'complete',
              },
            },
          ],
        },
      };
      final bytes = utf8.encode(jsonEncode(topicFrame));
      final checksum = crc32Hex(Uint8List.fromList(bytes));
      final per = (bytes.length / fragmentCount).ceil();
      for (var i = 0; i < fragmentCount; i++) {
        final start = i * per;
        final end = (start + per).clamp(0, bytes.length);
        frames.add({
          'wireVersion': 3,
          'kind': 'fragment',
          'deliveryKind': 'online',
          'logicalFrameId': 'lf-1',
          'logicalFrameOrdinal': 1,
          'topic': 'conversation/s1',
          'subscriptionId': 'sub-1',
          'fragmentIndex': i,
          'fragmentCount': fragmentCount,
          'logicalBytes': bytes.length,
          'checksum': {'algorithm': 'crc32', 'value': checksum},
          'dataBase64': base64Encode(bytes.sublist(start, end)),
        });
      }
      return TopicWireAssembler();
    }

    test('乱序分片 → 组装出 topic 帧', () {
      final frames = <Map<String, dynamic>>[];
      final asm = makeAssembler(frames);
      Map<String, dynamic>? out;
      for (final f in frames.reversed) {
        final r = asm.ingest(f);
        if (r != null) out = r;
      }
      expect(out, isNotNull);
      final tf = V4TopicFrame(out!);
      expect(tf.topic, 'conversation/s1');
      expect(tf.isDeltas, isTrue);
      expect(tf.deltas.single['op'], 'row.appended');
    });

    test('complete 直接透传内层帧', () {
      final asm = TopicWireAssembler();
      final out = asm.ingest({
        'wireVersion': 3,
        'kind': 'complete',
        'deliveryKind': 'initial',
        'logicalFrameId': 'lf-2',
        'logicalFrameOrdinal': 1,
        'topic': 'conversation/s1',
        'subscriptionId': 'sub-1',
        'frame': {
          'topic': 'conversation/s1',
          'subscriptionId': 'sub-1',
          'fromSeq': 0,
          'toSeq': 0,
          'sentAt': 0,
          'payload': {'kind': 'snapshot', 'snapshot': {}},
        },
      });
      expect(out, isNotNull);
      expect(V4TopicFrame(out!).isSnapshot, isTrue);
    });
  });

  group('行投影（§8）', () {
    test('assistantText/toolCall/subagent 关键字段', () {
      final r1 = V4Row({
        'rowId': 1, 'turnId': 't', 'kind': 'assistantText',
        'text': '你好', 'state': 'streaming',
      });
      expect(r1.kind, V4RowKind.assistantText);
      expect(r1.state, 'streaming');

      final r2 = V4Row({
        'rowId': 2, 'turnId': 't', 'kind': 'toolCall',
        'toolCallId': 'tc1', 'toolName': 'terminal',
        'status': 'running', 'inputText': 'ls',
        'output': {'text': 'file1\nfile2'},
      });
      expect(r2.kind, V4RowKind.toolCall);
      expect(r2.toolName, 'terminal');
      expect(r2.outputText, 'file1\nfile2');

      final r3 = V4Row({
        'rowId': 3, 'turnId': 't', 'kind': 'subagent',
        'status': 'running', 'summaryText': '探索中',
        'childSessionId': 'child-1',
      });
      expect(r3.childSessionId, 'child-1');
    });

    test('#18 项 5：entityId 与 actions（canEdit/canRetry/canFork）投影', () {
      final r = V4Row({
        'rowId': 5, 'turnId': 't', 'entityId': 'ent-5', 'kind': 'userInput',
        'text': '原始问题',
        'actions': {'canEdit': true, 'canRetry': false},
      });
      expect(r.entityId, 'ent-5');
      expect(r.canEdit, isTrue);
      expect(r.canRetry, isFalse);
      expect(r.canFork, isNull, reason: '未声明 = 未知');

      final rNoActions = V4Row({
        'rowId': 6, 'turnId': 't', 'kind': 'assistantText', 'text': '答',
      });
      expect(rNoActions.entityId, isNull);
      expect(rNoActions.canEdit, isNull);
    });

    test('#18 项 5：editUserQuery / retryTurn payload 形状（§9.3 zc）', () {
      final edit = V4Commands.editUserQueryPayload(5, 'ent-5', '改后的问题');
      expect(edit['target'], {'rowId': 5, 'entityId': 'ent-5'});
      expect(edit['newText'], '改后的问题');
      expect(edit['workspaceMode'], 'rewind');

      final retry = V4Commands.retryTurnPayload(7, 'ent-7');
      expect(retry['target'], {'rowId': 7, 'entityId': 'ent-7'});
      expect(retry.containsKey('newText'), isFalse);
    });

    test('未知 kind → unreadable 不崩溃（§20 前向兼容）', () {
      final r = V4Row({
        'rowId': 9, 'turnId': 't', 'kind': 'someFutureKind', 'text': 'x',
      });
      expect(r.kind, V4RowKind.unreadable);
      expect(r.sourceKind, 'someFutureKind');
    });
  });

  group('snapshot/deltas/sessions-index（§6/§7/§5.3）', () {
    final snapshotJson = '''
    {
      "runtimeInitialization": {"status": "ready", "attemptId": 1},
      "protocolVersion": 1,
      "sessionId": "sess-1", "logEpoch": "le1", "seq": 10, "revision": 3,
      "control": {"phase": "running", "sessionEnded": false, "canStop": true,
                   "stopState": "stoppable", "stopTargetKind": null,
                   "activeWorks": [], "lastError": null, "apiRetry": null},
      "availability": {}, "inputRouting": {"mode": "startNow"},
      "meta": {"title": "修桥", "titleSource": "generated"},
      "config": {"provider": "glm", "model": "glm-5.3", "thought": "high",
                  "thoughtLevels": ["off","low","high"], "followupMode": "queue"},
      "usage": {"contextWindow": {"usedTokens": 4200, "maxTokens": 100000,
                   "autoCompactThresholdTokens": null},
                 "cumulative": {"inputTokens": 1, "outputTokens": 2,
                   "cacheReadTokens": 3, "cacheWriteTokens": 4}},
      "queue": {"items": [], "autoDrain": true},
      "pendingInteractions": [
        {"interactionId": "i-1", "kind": "permission", "anchorRowId": 5,
         "createdAt": 1797696000000,
         "payload": {"kind": "permission", "toolCallId": "tc1",
           "toolName": "terminal", "summary": "执行 git push",
           "options": [{"optionId": "allow", "label": "允许"},
                        {"optionId": "deny", "label": "拒绝"}]}}
      ],
      "pendingCommands": [], "backgroundWorks": [],
      "subagents": {"revision": 1, "childSessionIds": ["child-1"],
                     "running": [], "endedTotal": 0},
      "rows": {"window": [
        {"rowId": 4, "turnId": "t1", "kind": "userInput", "text": "推一下",
         "origin": "realUser"},
        {"rowId": 5, "turnId": "t1", "kind": "reasoning", "text": "思考…",
         "state": "streaming"}
      ], "totalCount": 2, "firstRowId": 4}
    }
    ''';

    test('snapshot 投影：rows/usage/config/control/interactions', () {
      final s = V4Snapshot(jsonDecode(snapshotJson) as Map<String, dynamic>);
      expect(s.sessionId, 'sess-1');
      expect(s.revision, 3);
      expect(s.rowsWindow, hasLength(2));
      expect(s.rowsWindow.first.kind, V4RowKind.userInput);
      expect(s.contextUsage!.used, 4200);
      expect(s.contextUsage!.max, 100000);
      expect(s.config!['thought'], 'high');
      expect(s.control!['phase'], 'running');
      final inter = V4Interaction(s.pendingInteractions.single);
      expect(inter.kind, V4InteractionKind.permission);
      expect(inter.toolName, 'terminal');
      expect(inter.summary, '执行 git push');
      expect(inter.options.map((o) => o.optionId), ['allow', 'deny']);
    });

    test('delta ops 投影', () {
      final d = V4Delta({
        'op': 'row.delta',
        'rowId': 5,
        'path': 'text',
        'append': '继续',
      });
      expect(d.op, V4DeltaOp.rowDelta);
      expect(d.deltaRowId, 5);
      expect(d.path, 'text');
      expect(d.append, '继续');

      final d2 = V4Delta({'op': 'row.removed', 'fromRowId': 7});
      expect(d2.op, V4DeltaOp.rowRemoved);
      expect(d2.fromRowId, 7);

      final d3 = V4Delta({'op': 'state.updated', 'patch': {'revision': 4}});
      expect(d3.op, V4DeltaOp.stateUpdated);
      expect(d3.patch!['revision'], 4);
    });

    test('sessions-index snapshot + delta', () {
      final frame = V4SessionsIndexFrame({
        'topic': 'sessions-index/wk',
        'subscriptionId': 'sub',
        'fromSeq': 0,
        'toSeq': 1,
        'sentAt': 0,
        'payload': {
          'kind': 'snapshot',
          'snapshot': {
            'protocolVersion': 1,
            'workspaceId': 'w1',
            'logEpoch': 'le',
            'sessions': [
              {
                'sessionId': 's1', 'workspaceId': 'w1', 'title': 'T',
                'phase': 'running', 'sessionEnded': false,
                'hasBackgroundWork': false, 'lastActivityAt': 1797696000000,
                'lastAssistantPreview': '预览',
              },
            ],
          },
        },
      });
      expect(frame.isSnapshot, isTrue);
      final sessions = frame.sessions;
      expect(sessions, hasLength(1));
      expect(sessions.first.running, isTrue);
      expect(sessions.first.lastAssistantPreview, '预览');

      final deltaFrame = V4SessionsIndexFrame({
        'payload': {
          'kind': 'deltas',
          'deltas': [
            {'op': 'session.removed', 'sessionId': 's1'},
          ],
        },
      });
      final d = deltaFrame.delta;
      expect(d!.$1, 'session.removed');
      expect(d.$3, 's1');
    });
  });

  group('rpc-frame 累积 ack（§18）', () {
    test('部分进展不 ACK；收齐才推进累积 ackMessageSeq', () {
      final payload = Uint8List.fromList(List.generate(512 * 1024 * 2, (i) => i & 0xFF));
      final enc = RpcFrameEncoder(bridgeSessionId: 'b1');
      final frames = enc.encode(OutgoingRpcMessage(payload, 5));
      expect(frames, hasLength(2));
      final asm = RpcFrameAssembler();
      int? lastAck;
      for (final f in frames.take(frames.length - 1)) {
        lastAck = asm.ingest(f);
      }
      // 未收齐：不 ACK —— 桌面 processAck 是累积语义，ACK 了未收齐的序号会丢数据
      expect(lastAck, isNull);
      final finalAck = asm.ingest(frames.last);
      expect(finalAck, 5);
      // 重复帧（对端没及时收到 ACK 的重传）：只重发当前水位
      expect(asm.ingest(frames.last), 5);
    });

    test('乱序完成不越过空洞：后面先收齐也不 ACK，补齐后一次推进', () {
      final enc = RpcFrameEncoder(bridgeSessionId: 'b1b');
      final m1 = enc.encode(OutgoingRpcMessage(Uint8List.fromList(utf8.encode('one')), 1));
      final m2 = enc.encode(OutgoingRpcMessage(
          Uint8List.fromList(List.generate(512 * 1024 * 2, (i) => i & 0xFF)), 2));
      final m3 = enc.encode(OutgoingRpcMessage(Uint8List.fromList(utf8.encode('three')), 3));
      expect(m2, hasLength(2));
      final asm = RpcFrameAssembler();
      expect(asm.ingest(m1.single), 1);
      expect(asm.ingest(m3.single), isNull); // 2 未到：3 收齐也不能确认
      expect(asm.ingest(m2.first), isNull);
      expect(asm.ingest(m2.last), 3); // 2 补齐 → 水位一次推到 3
    });

    test('首达分片即定水位起点（不能等首个完成）', () {
      final enc = RpcFrameEncoder(bridgeSessionId: 'b1c');
      final big1 = enc.encode(OutgoingRpcMessage(
          Uint8List.fromList(List.generate(512 * 1024 * 2, (i) => i & 0x7F)), 1));
      final small2 = enc.encode(OutgoingRpcMessage(Uint8List.fromList(utf8.encode('s')), 2));
      final asm = RpcFrameAssembler();
      expect(asm.ingest(big1.first), isNull); // 1 的首片到达 → 起点 = 1
      expect(asm.ingest(small2.single), isNull); // 2 先完成：不越过 1
      expect(asm.ingest(big1.last), 2);
    });

    test('seq gap 触发 onGap（bridge-degraded 依据）', () {
      final enc = RpcFrameEncoder(bridgeSessionId: 'b2');
      final m1 = enc.encode(
          OutgoingRpcMessage(Uint8List.fromList(utf8.encode('a')), 1));
      // 768KB → 2 片（seq 2,3）
      final m2 = enc.encode(OutgoingRpcMessage(
          Uint8List.fromList(List.generate(512 * 1024 * 3 ~/ 2, (i) => 7)), 2));
      expect(m2, hasLength(2));
      final asm = RpcFrameAssembler();
      (int, int)? gap;
      asm.onGap = (seq, expected) => gap = (seq, expected);
      asm.ingest(m1.first); // seq=1
      // 丢掉 m2 的 seq=2 帧，直接喂 seq=3
      asm.ingest(m2.last);
      expect(gap, isNotNull);
      expect(gap!.$1, 3);
      expect(gap!.$2, 2);
    });
  });
}
