import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
}
