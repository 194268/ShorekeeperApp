import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import 'package:shorekeeper_app/adapters/antigravity_adapter.dart';

/// 复测 #17 项 4/5：AG 适配器重写为连接器承载后的回归测试——
/// 起本地 WebSocket 服务扮演 tooling/agy_connector.js，断言：
/// - 状态镜像：auth_ok → AdapterStatus(authenticated/connected)；
/// - listSessions 投影连接器会话（统一搜索的 AG 数据源，项 5）；
/// - openSession/respondApproval/interrupt 委托出站帧；
/// - switchModel 按 ACP config options 类别映射（model/thought_level）；
/// - SessionStateEvent 进统一事件流（首页列表刷新/回复完成提醒的触发源）；
/// - Custom Tabs / 探针路线已整体移除（loginFromUrl 返回明确引导）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late AntigravityAdapter adapter;
  final vault = InMemoryVault();
  WebSocket? serverSide;

  String goodToken = 'good';
  final frames = <Map<String, dynamic>>[];
  void Function(WebSocket ws, Map<String, dynamic> m)? onFrame;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    frames.clear();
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
        frames.add(m);
        onFrame?.call(ws, m);
      });
    });
    adapter = AntigravityAdapter();
    await adapter.init(vault, ConsoleAdapterLog());
  });

  tearDown(() async {
    await adapter.dispose();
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

  Future<void> connectReady() async {
    onFrame = (ws, m) {
      if (m['type'] == 'list') {
        ws.add(jsonEncode({
          'type': 'sessions',
          'items': [
            {
              'id': 's1',
              'title': 'AG 会话',
              'cwd': 'D:/proj',
              'updatedAt': 1730000000000,
            },
          ],
        }));
      }
    };
    // 存档装配 → 自动重连。
    await adapter.connector.connect(url(), 'good', secret: '');
    await pumpUntil(() => adapter.connector.connected, reason: '连接器应就绪');
    await pumpUntil(() => adapter.connector.sessions.isNotEmpty);
  }

  test('状态镜像：连接器 ready → AdapterStatus authenticated/connected', () async {
    await connectReady();
    await pumpUntil(() => adapter.status.value.auth == AuthState.authenticated &&
        adapter.status.value.link == LinkState.connected);
  });

  test('listSessions 投影连接器会话（项 5：AG 进统一搜索数据源）', () async {
    await connectReady();
    final rows = await adapter.listSessions();
    expect(rows.length, 1);
    expect(rows.single.platform, AgentPlatform.antigravity);
    expect(rows.single.sessionId, 's1');
    expect(rows.single.title, 'AG 会话');
    expect(rows.single.subtitle, 'D:/proj');
  });

  test('openSession → open 出站帧 + activeSessionId；审批应答带 optionId', () async {
    await connectReady();
    Map<String, dynamic>? opened;
    onFrame = (ws, m) {
      if (m['type'] == 'open') {
        opened = m;
        ws.add(jsonEncode({'type': 'history_end', 'sessionId': m['sessionId']}));
      }
    };
    await adapter.openSession('s1');
    await pumpUntil(() => opened != null, reason: 'open 帧应出站');
    expect(adapter.connector.activeSessionId, 's1');

    await adapter.respondApproval(
        'ap-1',
        const ApprovalOption(
            optionId: 'allow_once', label: '允许一次', kind: ApprovalKind.allowOnce));
    await pumpUntil(() => frames.any((f) => f['type'] == 'approval_answer'));
    expect(
        frames.lastWhere((f) => f['type'] == 'approval_answer')['optionId'],
        'allow_once');

    await adapter.interrupt('s1');
    await pumpUntil(() => frames.any((f) => f['type'] == 'interrupt'));
  });

  test('switchModel 按 ACP config option 类别映射（model / thought_level）', () async {
    await connectReady();
    final configs = <Map<String, dynamic>>[];
    onFrame = (ws, m) {
      if (m['type'] == 'new') {
        ws.add(jsonEncode({'type': 'session_new', 'sessionId': 'n1'}));
        ws.add(jsonEncode({
          'type': 'session_state',
          'sessionId': 'n1',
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
              'currentValue': 'low',
              'options': [
                {'value': 'low', 'name': '低'},
                {'value': 'high', 'name': '高'},
              ],
            },
          ],
        }));
      } else if (m['type'] == 'set_config') {
        configs.add(m);
      }
    };
    adapter.connector.newSession();
    await pumpUntil(() => adapter.connector.configOf('n1').isNotEmpty);

    await adapter.switchModel('n1', model: 'Claude Sonnet');
    await pumpUntil(() => configs.isNotEmpty);
    expect(configs.last['configId'], 'model');
    expect(configs.last['value'], 'claude-sonnet',
        reason: '按选项 name 匹配到 ACP value');

    await adapter.switchModel('n1', thought: 'high');
    await pumpUntil(() => configs.length == 2);
    expect(configs.last['configId'], 'thought');
    expect(configs.last['value'], 'high');
  });

  test('统一事件流：连接器转录事件触发 SessionStateEvent（首页刷新/提醒触发源）',
      () async {
    await connectReady();
    final events = <AgentEvent>[];
    final sub = adapter.events.listen(events.add);
    adapter.connector.openSession('s1');
    serverSide!.add(jsonEncode({
      'type': 'turn',
      'sessionId': 's1',
      'kind': 'text',
      'text': '流式回复',
    }));
    await pumpUntil(
        () => events.any((e) => e is SessionStateEvent && e.sessionId == 's1'),
        reason: '连接器活跃会话事件应进统一流');
    await sub.cancel();
  });

  test('项 4：Custom Tabs / 探针路线已移除——loginFromUrl 明确引导连接器', () async {
    final r = await adapter.loginFromUrl(
        Uri.parse('https://antigravity.google.com/r/abc'));
    expect(r.ok, isFalse);
    expect(r.error, contains('连接器'));
    expect(r.error, contains('agy acp'));
  });

  test('listSessions 未连接时返回空（不编造）', () async {
    expect(await adapter.listSessions(), isEmpty);
  });
}
