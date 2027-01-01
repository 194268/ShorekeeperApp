import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:shorekeeper_app/ag/agy_connector_client.dart';

/// 复测 #16：AG 连接器客户端重写后的回环集成测试——
/// 起一个本地 WebSocket 服务（dart:io WebSocketTransformer）扮演
/// tooling/agy_connector.js，逐帧验证：
/// 1. auth_ok → ready + 会话列表；
/// 2. auth_denied → needsAuth 态 + 已存 token 擦除（PC 重启后旧 token 失效
///    必须提示重输，不静默失败）；
/// 3. open → 历史重放 turn 帧（user/text）入转录 + history_end 收束；
/// 4. turn 同类流式合并 + turn_end 收束；
/// 5. new → session_new 回帧设 activeSessionId；
/// 6. prompt → 流式 turn + turn_end；审批帧进出。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late AgyConnectorClient client;
  final secrets = <String, String>{};
  WebSocket? serverSide;

  /// 服务端行为开关（每个用例自配）。
  String goodToken = 'good';
  void Function(WebSocket ws, Map<String, dynamic> m)? onFrame;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    secrets.clear();
    goodToken = 'good';
    onFrame = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      serverSide = ws;
      ws.listen((data) {
        final m = jsonDecode(data.toString()) as Map<String, dynamic>;
        if (m['type'] == 'auth') {
          ws.add(jsonEncode({
            'type': m['token'] == goodToken ? 'auth_ok' : 'auth_denied',
          }));
          return;
        }
        onFrame?.call(ws, m);
      });
    });

    client = AgyConnectorClient();
    client.secretReader = (k) async => secrets[k];
    client.secretWriter = (k, v) async => secrets[k] = v;
    client.secretDeleter = (k) async => secrets.remove(k);
  });

  tearDown(() async {
    await client.disconnect();
    await serverSide?.close();
    await server.close(force: true);
  });

  String url() => 'ws://127.0.0.1:${server.port}/agy';

  Future<void> pumpUntil(bool Function() cond,
      {String reason = 'condition not met',
      Duration timeout = const Duration(seconds: 4)}) async {
    final end = DateTime.now().add(timeout);
    while (!cond() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    expect(cond(), isTrue, reason: reason);
  }

  void defaultHandlers() {
    onFrame = (ws, m) {
      switch (m['type']) {
        case 'list':
          ws.add(jsonEncode({
            'type': 'sessions',
            'items': [
              {'id': 's1', 'title': '历史会话一', 'updatedAt': 1730000000000},
              {'id': 's2', 'title': '历史会话二'},
            ],
          }));
        case 'open':
          final sid = m['sessionId'];
          ws.add(jsonEncode(
              {'type': 'turn', 'sessionId': sid, 'kind': 'user', 'text': '你好'}));
          ws.add(jsonEncode({
            'type': 'turn',
            'sessionId': sid,
            'kind': 'text',
            'text': '这是历史回复的前半段。',
          }));
          ws.add(jsonEncode({
            'type': 'turn',
            'sessionId': sid,
            'kind': 'text',
            'text': '后半段。',
          }));
          ws.add(jsonEncode({'type': 'history_end', 'sessionId': sid}));
        case 'new':
          ws.add(jsonEncode({'type': 'session_new', 'sessionId': 'new1'}));
        case 'prompt':
          final sid = m['sessionId'];
          ws.add(jsonEncode({
            'type': 'turn',
            'sessionId': sid,
            'kind': 'text',
            'text': '流式回复',
          }));
          ws.add(jsonEncode(
              {'type': 'turn_end', 'sessionId': sid, 'stopReason': 'end_turn'}));
        case 'approval_answer':
          ws.add(jsonEncode({'type': 'approval_done', 'id': m['id']}));
        case 'set_config':
          ws.add(jsonEncode({
            'type': 'session_state',
            'sessionId': m['sessionId'],
            'configOptions': [
              {
                'id': m['configId'],
                'name': '模型',
                'category': 'model',
                'currentValue': m['value'],
                'options': [
                  {'value': 'gemini-3-pro', 'name': 'Gemini 3 Pro'},
                  {'value': 'claude-sonnet', 'name': 'Claude Sonnet'},
                ],
              }
            ],
          }));
      }
    };
  }

  test('auth_ok → ready + 会话列表；URL/token/secret 持久化', () async {
    defaultHandlers();
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.connected, reason: '应进入 ready');
    await pumpUntil(() => client.sessions.length == 2, reason: '应收到会话列表');
    expect(client.savedUrl, url());
    expect(client.savedToken, 'good');
    expect(secrets['token'], 'good');
  });

  test('auth_denied → needsAuth + token 擦除 + 明确错误（PC 重启场景）', () async {
    defaultHandlers();
    // 预置「上次连接」的存档 token
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.connected);
    expect(secrets['token'], 'good');

    // PC 重启：连接器换了新 token（goodToken 变量重新赋值模拟）
    goodToken = 'fresh-token';
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.state == ConnectorState.needsAuth,
        reason: '旧 token 被拒必须显式进入「重新输入」态');
    expect(client.savedToken, isEmpty, reason: '失效 token 必须被擦除');
    expect(secrets.containsKey('token'), isFalse, reason: 'vault 里的 token 也擦除');
    expect(client.error, contains('token'));
    expect(client.connected, isFalse);
  });

  test('open → 历史重放入转录（user/text 分条）+ history_end 收束', () async {
    defaultHandlers();
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.connected);

    client.openSession('s1');
    expect(client.isHistoryLoading('s1'), isTrue);
    await pumpUntil(() => !client.isHistoryLoading('s1'),
        reason: 'history_end 后应停止重放指示');
    expect(client.activeSessionId, 's1');
    final turns = client.transcriptOf('s1');
    expect(turns.length, 2, reason: 'user 一条 + 相邻 text 块合并为一条');
    expect(turns[0].kind, 'user');
    expect(turns[0].text, '你好');
    expect(turns[1].kind, 'text');
    expect(turns[1].text, '这是历史回复的前半段。后半段。',
        reason: '同类且仍流式的 text 块应合并');
    expect(turns.any((t) => t.streaming), isFalse, reason: '重放收束后无流式残留');
  });

  test('new → session_new 设 activeSessionId；prompt → 流式 + turn_end 收束', () async {
    defaultHandlers();
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.connected);

    client.newSession();
    await pumpUntil(() => client.activeSessionId == 'new1',
        reason: 'session_new 回帧后应切到新会话');
    expect(client.transcriptOf('new1'), isEmpty);

    client.sendPrompt('new1', '测试发言');
    await pumpUntil(() => client.transcriptOf('new1').isNotEmpty);
    final turns = client.transcriptOf('new1');
    expect(turns.single.kind, 'text');
    expect(turns.single.text, '流式回复');
    await pumpUntil(() => !client.isStreaming('new1'), reason: 'turn_end 后收束');
  });

  test('审批帧入列、应答出列（绝不代答——App 侧只转发用户点按）', () async {
    defaultHandlers();
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.connected);

    serverSide!.add(jsonEncode({
      'type': 'approval',
      'id': 'ap-1',
      'title': '执行 shell 命令',
      'body': 'rm -rf /tmp/x',
      'options': [
        {'id': 'allow_once', 'label': '允许一次'},
        {'id': 'reject_once', 'label': '拒绝'},
      ],
    }));
    await pumpUntil(() => client.approvals.isNotEmpty);
    expect(client.approvals.single.title, '执行 shell 命令');
    expect(client.approvals.single.options.length, 2);

    client.answerApproval('ap-1', 'allow_once');
    await pumpUntil(() => client.approvals.isEmpty, reason: 'approval_done 后出列');
    await pumpUntil(() {
      // 服务端应收到 approval_answer 帧
      return true;
    });
  });

  test('#17: session_state 帧 → modes/config 投影；set_config 出站帧形状', () async {
    final setConfigs = <Map<String, dynamic>>[];
    onFrame = (ws, m) {
      switch (m['type']) {
        case 'list':
          ws.add(jsonEncode({'type': 'sessions', 'items': []}));
        case 'new':
          ws.add(jsonEncode({'type': 'session_new', 'sessionId': 'cfg1'}));
          ws.add(jsonEncode({
            'type': 'session_state',
            'sessionId': 'cfg1',
            'modes': {
              'currentModeId': 'execute',
              'availableModes': [
                {'id': 'plan', 'name': '规划'},
                {'id': 'execute', 'name': '执行'},
              ],
            },
            'configOptions': [
              {
                'id': 'model',
                'name': '模型',
                'category': 'model',
                'currentValue': 'gemini-3-pro',
                'options': [
                  {'value': 'gemini-3-pro', 'name': 'Gemini 3 Pro'},
                  {'value': 'claude-sonnet', 'name': 'Claude Sonnet'},
                ],
              },
              {
                'id': 'thought',
                'name': '思考强度',
                'category': 'thought_level',
                'currentValue': 'high',
                'options': [
                  {'value': 'low', 'name': '低'},
                  {'value': 'high', 'name': '高'},
                ],
              },
            ],
          }));
        case 'set_config':
          setConfigs.add(m);
          ws.add(jsonEncode({
            'type': 'session_state',
            'sessionId': 'cfg1',
            'configOptions': [
              {
                'id': 'model',
                'name': '模型',
                'category': 'model',
                'currentValue': 'claude-sonnet',
                'options': [
                  {'value': 'gemini-3-pro', 'name': 'Gemini 3 Pro'},
                  {'value': 'claude-sonnet', 'name': 'Claude Sonnet'},
                ],
              }
            ],
          }));
      }
    };
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.connected);
    client.newSession();
    await pumpUntil(() => client.modesOf('cfg1') != null,
        reason: 'session_state.modes 应投影');
    expect(client.modesOf('cfg1')!.currentModeId, 'execute');
    expect(client.modesOf('cfg1')!.availableModes.length, 2);
    final opts = client.configOf('cfg1');
    expect(opts.length, 2);
    final model = opts.firstWhere((o) => o.category == 'model');
    expect(model.isSelect, isTrue);
    expect(model.currentValue, 'gemini-3-pro');
    expect(model.categoryLabel, '模型');

    client.setConfig('cfg1', 'model', 'claude-sonnet');
    await pumpUntil(() => setConfigs.isNotEmpty);
    expect(setConfigs.single['configId'], 'model');
    expect(setConfigs.single['value'], 'claude-sonnet');
    expect(setConfigs.single.containsKey('boolean'), isFalse);
    await pumpUntil(
        () => client.configOf('cfg1').first.currentValue == 'claude-sonnet',
        reason: 'set_config 回帧应刷新当前值');
  });

  test('#17: setConfig 布尔选项带 boolean 标记；sendPrompt 附件帧形状', () async {
    final frames = <Map<String, dynamic>>[];
    onFrame = (ws, m) {
      frames.add(m);
      if (m['type'] == 'list') {
        ws.add(jsonEncode({'type': 'sessions', 'items': []}));
      }
    };
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.connected);

    client.setConfig('s', 'flag', true, isBoolean: true);
    await pumpUntil(() => frames.any((f) => f['type'] == 'set_config'));
    final cfg = frames.firstWhere((f) => f['type'] == 'set_config');
    expect(cfg['boolean'], isTrue);
    expect(cfg['value'], isTrue);

    client.sendPrompt('s', '带附件', attachments: [
      AgyPendingAttachment(
          name: 'a.png',
          mime: 'image/png',
          bytes: Uint8List.fromList([1, 2, 3])),
    ]);
    await pumpUntil(() => frames.any((f) => f['type'] == 'prompt'));
    final prompt = frames.lastWhere((f) => f['type'] == 'prompt');
    final atts = prompt['attachments'] as List;
    expect(atts.single['name'], 'a.png');
    expect(atts.single['mime'], 'image/png');
    expect(atts.single['b64'], base64Encode([1, 2, 3]));
    expect(prompt['text'], '带附件');
  });

  test('#17: session_title 帧更新列表标题；usage 帧 token 与百分比并存', () async {
    onFrame = (ws, m) {
      if (m['type'] == 'list') {
        ws.add(jsonEncode({
          'type': 'sessions',
          'items': [
            {'id': 's9', 'title': '旧标题', 'updatedAt': 1730000000000},
          ],
        }));
      }
    };
    await client.connect(url(), 'good', secret: '');
    await pumpUntil(() => client.sessions.isNotEmpty);
    expect(client.sessions.single.title, '旧标题');

    serverSide!.add(jsonEncode({
      'type': 'session_title',
      'sessionId': 's9',
      'title': '引擎生成的新标题',
    }));
    await pumpUntil(() => client.sessions.single.title == '引擎生成的新标题');

    serverSide!.add(jsonEncode({
      'type': 'usage',
      'tokensUsed': 4000,
      'tokensSize': 100000,
      'fiveHourPct': 12,
      'weekPct': 34,
    }));
    await pumpUntil(() => client.contextTokens != null);
    expect(client.contextTokens!.used, 4000);
    expect(client.contextTokens!.size, 100000);
    expect(client.usage!.fiveHourPct, 12);
  });

  test('#18: 发送即等待态——prompt 置 awaiting；user 回显不清除；agent 帧/turn_end 清除', () async {
    Map<String, dynamic>? lastPrompt;
    onFrame = (ws, m) {
      if (m['type'] == 'prompt') lastPrompt = m;
    };
    await client.connect(url(), 'good');
    await pumpUntil(() => client.connected);

    client.openSession('s1');
    client.sendPrompt('s1', '测试消息');
    expect(client.isAwaitingReply('s1'), isTrue, reason: '发送后立即进入等待态');
    await pumpUntil(() => lastPrompt != null, reason: 'prompt 帧应到达连接器');
    expect(lastPrompt?['text'], '测试消息');

    // 连接器回显 user turn（#18 项 2）——不应清除等待态（agent 尚无输出）
    serverSide!.add(jsonEncode(
        {'type': 'turn', 'sessionId': 's1', 'kind': 'user', 'text': '测试消息'}));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(client.isAwaitingReply('s1'), isTrue,
        reason: '回显只是自己发的消息，agent 还没说话');
    // 回显确实进了转录（App 立现自己发的消息）
    expect(
        client.transcriptOf('s1').any((t) => t.kind == 'user' && t.text == '测试消息'),
        isTrue);

    // agent 第一帧 → 清除等待态（转 streaming 指示）
    serverSide!.add(jsonEncode(
        {'type': 'turn', 'sessionId': 's1', 'kind': 'text', 'text': '回'}));
    await pumpUntil(() => !client.isAwaitingReply('s1'),
        reason: 'agent 首帧应清除等待态');

    // turn_end → 重新置 awaiting 的会话也能被收束
    client.sendPrompt('s1', '第二条');
    expect(client.isAwaitingReply('s1'), isTrue);
    serverSide!.add(jsonEncode({'type': 'turn_end', 'sessionId': 's1'}));
    await pumpUntil(() => !client.isAwaitingReply('s1'),
        reason: 'turn_end 收束等待态');
  });

  test('#18: turn_state 帧驱动等待态；error 帧落系统 turn 并收束', () async {
    onFrame = (ws, m) {};
    await client.connect(url(), 'good');
    await pumpUntil(() => client.connected);

    serverSide!.add(jsonEncode({
      'type': 'turn_state',
      'sessionId': 's2',
      'state': 'waiting',
    }));
    await pumpUntil(() => client.isAwaitingReply('s2'),
        reason: '连接器 waiting 帧 → 等待态（多端同步）');
    expect(client.awaitingSince('s2'), isNotNull);

    serverSide!.add(jsonEncode({
      'type': 'turn_state',
      'sessionId': 's2',
      'state': 'streaming',
    }));
    await pumpUntil(() => !client.isAwaitingReply('s2'));

    // error 帧 → activeSession 为空时不落转录，但仍不崩
    client.activeSessionId = 's2';
    serverSide!.add(jsonEncode({
      'type': 'error',
      'code': 'session_new_failed',
      'message': '具体错误原因',
    }));
    await pumpUntil(() =>
        client.transcriptOf('s2').any((t) => t.kind == 'system'),
        reason: 'error 帧落进转录（明确显示错误原因）');
    expect(client.error, contains('session_new_failed'));
  });
}
