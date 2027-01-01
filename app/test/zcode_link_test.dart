// ZCode 远控引导链端到端模拟（复测「已连接 relay 但尚无会话」回归）。
//
// 假 relay + 假桌面端按桌面 main/host bundle 的实证语义行事：
// - relay 对终端立刻回 auth_ack(matched)，但桌面端要等**自己**的心跳应答才进入
//   paired，之前到达的终端 data 帧被静默丢弃（`handleMessage`：
//   `t.type==="data"&&this.state==="paired"`）；
// - bootstrap-request 登记终端归属（terminalClientSessionId 稳定）；
// - workspace-bridge-open 用现算 workspaceKey（identity?.trim() || path）开桥，
//   ready 后宿主通道服务推 Initialize `[200]`；
// - 桥上是通道 RPC 二进制值流（hello/initialize/listTasks/subscribe…）。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:zcode_client/zcode_client.dart';
import 'package:shorekeeper_app/adapters/zcode_adapter.dart';

const _wsPath = 'D:\\VCP\\ShorekeeperApp';
const _wsKey = 'D:\\VCP\\ShorekeeperApp';

class _Token implements TerminalTokenProvider {
  @override
  Future<String> fetchToken(String apiOrigin) async => 'A' * 21 + 'g';
}

class _QuietLog implements AdapterLog {
  final lines = <String>[];
  @override
  void line(String scope, String message) => lines.add('[$scope] $message');
}

class _Socket implements RelaySocket {
  final _in = StreamController<String>.broadcast();
  final void Function(Map<String, dynamic>) onOut;
  _Socket(this.onOut);

  void push(Map<String, dynamic> j) => _in.add(jsonEncode(j));

  @override
  Stream<Object?> get stream => _in.stream;

  @override
  void add(Object data) =>
      onOut(Map<String, dynamic>.from(jsonDecode(data as String) as Map));

  @override
  Future<void> close() async {}
}

/// 假桌面端：relay 侧 + 窗口控制 + 工作区桥 + 宿主通道服务。
class _Desktop {
  late final _Socket socket = _Socket(handle);

  /// 桌面端进入 paired 的延迟（终端已 paired 之后 —— 它靠自己的心跳得知配对）。
  static const pairedAfter = Duration(milliseconds: 1200);

  _Desktop();

  DateTime? _connectedAt;
  bool get desktopPaired =>
      _connectedAt != null && DateTime.now().difference(_connectedAt!) >= pairedAfter;

  int dropped = 0;
  final bootstraps = <Map<String, dynamic>>[];
  final bridgeOpens = <Map<String, dynamic>>[];
  final viewUpdates = <Map<String, dynamic>>[];
  final acks = <int>[];
  final commands = <Map<String, dynamic>>[];
  final listenIds = <String, int>{};
  final handshakes = <String, dynamic>{};
  String? terminalOwner;
  String? bridgeSessionId;
  int? bridgeGeneration;
  String? recoveryId;
  int _seq = 0;
  int _msgSeq = 0;
  bool sessionsIndexFails = false;

  void handle(Map<String, dynamic> f) {
    switch (f['type']) {
      case 'auth_init':
        _connectedAt ??= DateTime.now();
        socket.push({
          'type': 'auth_ack',
          'device_sid': f['device_sid'],
          'terminal_sid': 'TS-1',
          'pair_status': 'matched',
        });
      case 'pair_status_query':
        socket.push({'type': 'pair_status_ack', 'pair_status': 'matched'});
      case 'data':
        final p = f['payload'] as Map<String, dynamic>;
        if (!desktopPaired) {
          dropped++; // 桌面端：未 paired 时丢弃终端 data 帧
          return;
        }
        onPayload(p);
    }
  }

  /// relay → 终端：payload 包在 {type:"data", payload} 里下发。
  void send(Map<String, dynamic> payload) =>
      socket.push({'type': 'data', 'payload': payload});

  void onPayload(Map<String, dynamic> p) {
    switch (p['zcode_type']) {
      case 'bootstrap-request':
        // ensureTerminalOwner：同 id 幂等；换 id = 终止旧归属并作废桥
        if (terminalOwner != null && terminalOwner != p['terminalClientSessionId']) {
          throw StateError('terminal owner changed → bridge would be invalidated');
        }
        terminalOwner = p['terminalClientSessionId'] as String?;
        bootstraps.add(p);
        send({
          'zcode_type': 'bootstrap-response',
          'requestId': p['requestId'],
          'success': true,
          'result': {
            'windowControlSessionId': 'win-1',
            'desktopAppVersion': '4.2.1',
            'workspaces': [
              {'workspacePath': _wsPath, 'label': 'ShorekeeperApp', 'kind': 'local'},
            ],
          },
        });
      case 'workspace-bridge-open':
        bridgeOpens.add(p);
        if (p['workspaceKey'] != _wsKey) {
          send({
            'zcode_type': 'workspace-bridge-error',
            'requestId': p['requestId'],
            'bridgeSessionId': p['bridgeSessionId'],
            'reason': 'workspace-not-found',
            'error': '目标工作区不在当前桌面窗口中',
          });
          return;
        }
        if (p['terminalClientSessionId'] != terminalOwner) {
          send({
            'zcode_type': 'workspace-bridge-error',
            'requestId': p['requestId'],
            'bridgeSessionId': p['bridgeSessionId'],
            'reason': 'terminal-session-ended',
            'error': 'Terminal page session has ended; bootstrap is required.',
          });
          return;
        }
        if (bridgeSessionId == p['bridgeSessionId']) {
          send({
            'zcode_type': 'workspace-bridge-error',
            'requestId': p['requestId'],
            'bridgeSessionId': p['bridgeSessionId'],
            'reason': 'degraded',
            'error': 'Degraded workspace bridge must be rebuilt with a new transport identity.',
          });
          return;
        }
        bridgeSessionId = p['bridgeSessionId'] as String;
        bridgeGeneration = p['bridgeGeneration'] as int?;
        recoveryId = p['recoveryId'] as String?;
        send({
          'zcode_type': 'workspace-bridge-ready',
          'requestId': p['requestId'],
          'bridgeSessionId': bridgeSessionId,
          'bridgeGeneration': bridgeGeneration,
          if (recoveryId != null) 'recoveryId': recoveryId,
          'bridge': {'kind': 'local'},
        });
        // 宿主 ChannelServer 构造即发 Initialize
        Future<void>.delayed(const Duration(milliseconds: 20), () {
          reply(200, null, null);
        });
      case 'mobile-view-state-update':
        viewUpdates.add(p);
      case 'rpc-frame-ack':
        acks.add(p['ackMessageSeq'] as int);
      case 'rpc-frame':
        _onFrame(p);
    }
  }

  void _onFrame(Map<String, dynamic> p) {
    final bytes = base64Decode(p['dataBase64'] as String);
    _onBody(Uint8List.fromList(bytes));
  }

  void _onBody(Uint8List body) {
    final r = IpcReader(body);
    final header = readValue(r) as List;
    final type = header[0] as int;
    final id = header[1] as int;
    final channel = header[2] as String;
    final name = header[3] as String;
    final arg = r.eof ? null : readValue(r);
    // call 的参数值是 args 列表（宿主按位置展开）；事件监听则是自由值（scope）
    final args = arg is List ? arg : (arg == null ? const <Object?>[] : [arg]);
    final a0 = args.isEmpty ? null : args.first;
    if (type == 103) return; // dispose
    if (type == 102) {
      listenIds[name] = id; // 事件监听登记（宿主不单独应答）
      return;
    }
    if (type != 100) {
      reply(202, id, 'unexpected request type $type');
      return;
    }
    switch ('$channel.$name') {
      case 'zcode-agent.helloConversationV4':
        reply(201, id, {
          'kind': 'hello',
          'protocolVersion': 3,
          'connectionId': 'conn-1',
          'clientMode': 'terminal-client',
          'serverTime': DateTime.now().millisecondsSinceEpoch,
        });
      case 'zcode-agent.initializeConversationV4':
        handshakes.addAll(a0 as Map<String, dynamic>);
        reply(201, id, null);
      case 'zcode-agent.onDynamicConversationFrame':
      case 'zcode-agent.onDynamicSessionsIndexFrame':
        reply(202, id, 'listen must be 102');
      case 'zcode-agent.subscribeSessionsIndexV4':
        if (sessionsIndexFails) {
          reply(202, id, 'fault.runtime.unavailable');
          return;
        }
        reply(201, id, {
          'ack': {'subscriptionId': 'si-1', 'logEpoch': 'le-1'}
        });
        fire('onDynamicSessionsIndexFrame', {
          'kind': 'complete',
          'topic': 'sessions-index/$_wsKey',
          'frame': {
            'topic': 'sessions-index/$_wsKey',
            'subscriptionId': 'si-1',
            'fromSeq': 0,
            'toSeq': 1,
            'logEpoch': 'le-1',
            'payload': {
              'kind': 'snapshot',
              'snapshot': {
                'workspaceId': _wsKey,
                'logEpoch': 'le-1',
                'sessions': [
                  {
                    'sessionId': 'sess_old',
                    'title': '旧会话（索引标题）',
                    'phase': 'running',
                    'lastActivityAt': DateTime.now().millisecondsSinceEpoch - 3600_000,
                    'lastAssistantPreview': '正在跑…',
                  },
                ],
              },
            },
          },
        });
      case 'zcode-agent.subscribeConversationV4':
        final sid = (a0 as Map)['sessionId'] as String;
        reply(201, id, {
          'ack': {'subscriptionId': 'sub-$sid', 'logEpoch': 'le-1'}
        });
        fire('onDynamicConversationFrame', {
          'kind': 'complete',
          'topic': 'conversation/$sid',
          'frame': {
            'topic': 'conversation/$sid',
            'subscriptionId': 'sub-$sid',
            'fromSeq': 0,
            'toSeq': 4,
            'logEpoch': 'le-1',
            'payload': {
              'kind': 'snapshot',
              'snapshot': {
                'sessionId': sid,
                'logEpoch': 'le-1',
                'seq': 4,
                'revision': 2,
                'rows': {
                  'window': [
                    {'rowId': 1, 'kind': 'userInput', 'text': '你好'},
                    {
                      'rowId': 2,
                      'kind': 'assistantText',
                      'text': '在的',
                      'state': 'complete',
                    },
                  ],
                  'totalCount': 2,
                },
                'control': {'phase': 'completedSuccess'},
              },
            },
          },
        });
      case 'zcode-task.listTasks':
        reply(201, id, [
          {
            'taskId': 'sess_new',
            'title': '修复登录',
            'status': 'completedSuccess',
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
            'workspacePath': _wsPath,
          },
          {
            'taskId': 'sess_old',
            'title': '旧会话',
            'status': 'running',
            'updatedAt': DateTime.now().millisecondsSinceEpoch - 3600_000,
            'workspacePath': _wsPath,
          },
          {
            'taskId': 'sess_arch',
            'title': '归档的',
            'updatedAt': DateTime.now().millisecondsSinceEpoch - 7200_000,
            'workspacePath': 'D:\\other\\workspace', // 别的工作区：应被过滤
          },
        ]);
      case 'zcode-task.listPinnedTasks':
        reply(201, id, []);
      case 'zcode-task.listArchivedTasks':
        reply(201, id, [
          {'taskId': 'sess_gone', 'workspacePath': _wsPath},
        ]);
      case 'zcode-agent.sendConversationCommandV4':
        commands.add(a0 as Map<String, dynamic>);
        final env = (a0 as Map)['envelope'] as Map<String, dynamic>;
        // §9.4 命令结果 union：createSession 带回新 sessionId（复测 #0）
        reply(201, id, {
          'status': 'accepted',
          'commandId': env['commandId'],
          'revisionAtDecision': 1,
          if (env['type'] == 'createSession')
            'result': {
              'type': 'createSession',
              'sessionId': 'sess_created',
              'input': {'delivery': 'startNow', 'inputId': 'in-1'},
            },
        });
      default:
        reply(202, id, 'fault.unknown $channel.$name');
    }
  }

  void fire(String event, Map<String, dynamic> wire) {
    final id = listenIds[event];
    if (id == null) return;
    reply(204, id, wire);
  }

  /// 桌面端通知：桥降级（终端必须换新身份重开）。
  void degrade() => send({
        'zcode_type': 'bridge-degraded',
        'bridgeSessionId': bridgeSessionId,
        'bridgeGeneration': bridgeGeneration,
        if (recoveryId != null) 'recoveryId': recoveryId,
        'reason': 'buffer-overflow',
      });

  void reply(int type, int? id, Object? data) {
    final b = BytesBuilder();
    writeValue(b, id == null ? <Object?>[type] : <Object?>[type, id]);
    writeValue(b, data);
    final bytes = b.toBytes();
    send({
      'zcode_type': 'rpc-frame',
      'bridgeSessionId': bridgeSessionId,
      'bridgeGeneration': bridgeGeneration,
      if (recoveryId != null) 'recoveryId': recoveryId,
      'seq': ++_seq,
      'messageSeq': ++_msgSeq,
      'fragmentIndex': 0,
      'fragmentCount': 1,
      'messageBytes': bytes.length,
      'checksum': {'algorithm': 'crc32', 'value': crc32Hex(bytes)},
      'dataBase64': base64Encode(bytes),
    });
  }
}

Future<ZcodeAdapter> _login(_Desktop d) async {
  final a = ZcodeAdapter(socketFactory: (_) async => d.socket, tokenProvider: _Token());
  await a.init(InMemoryVault(), _QuietLog());
  final r = await a.loginFromUrl(Uri.parse(
      'https://zcode.z.ai/remote/v4?app_version=4.2.1&sid=SYNTHSID&mid=SYNTHMID&name=PC'));
  expect(r.ok, isTrue, reason: r.error);
  return a;
}

Future<bool> _until(Future<bool> Function() cond, [int ms = 15000]) async {
  final sw = Stopwatch()..start();
  while (sw.elapsedMilliseconds < ms) {
    if (await cond()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  return await cond();
}

void main() {
  test('桌面端 paired 前丢弃 data 帧 → bootstrap 自动重试 → 开桥 → 握手 → 会话列表到达', () async {
    final d = _Desktop();
    final a = await _login(d);
    expect(await _until(() async => a.linkPhase == 'ready'), isTrue,
        reason: 'phase=${a.linkPhase} ${a.linkPhaseDetail}\n${a.debugLog().join('\n')}');

    // 根因复现：首发 bootstrap 被桌面端丢弃（未处理），第 2 次才被处理
    expect(d.dropped, 1);
    expect(d.bootstraps, hasLength(1));
    // terminalClientSessionId 全程稳定（换 id 会作废终端归属/桥）
    expect(d.bootstraps.map((b) => b['terminalClientSessionId']).toSet(), hasLength(1));
    // 开桥带现算 workspaceKey（列表项里没有 workspaceKey 字段）
    expect(d.bridgeOpens.single['workspaceKey'], _wsKey);
    expect(d.bridgeOpens.single['terminalClientSessionId'], d.terminalOwner);
    // 手机视图状态已上报
    expect(d.viewUpdates.single['viewState']['activeWorkspaceKey'], _wsKey);
    // 握手：hello → initialize，clientId 为 initialize 用的同一个
    expect(d.handshakes['kind'], 'clientHello');
    expect(d.handshakes['clientKind'], 'mobileApp');

    // 会话列表：任务列表为主来源，按最近活动倒序，归档与外工作区任务不出现
    final sessions = await a.listSessions();
    expect(sessions.map((s) => s.sessionId).toList(), ['sess_new', 'sess_old']);
    expect(sessions.first.title, '修复登录');
    expect(sessions.first.status, SessionStatus.completed);
    // sessions-index 快照已应用：阶段与预览来自索引，真标题不被占位覆盖
    expect(
        await _until(() async =>
            (await a.listSessions()).last.subtitle == '正在跑…'),
        isTrue);
    final again = await a.listSessions();
    expect(again.last.status, SessionStatus.running);
    expect(again.last.title, '旧会话（索引标题）');
    // 入站逻辑消息全部累积 ACK
    expect(d.acks, isNotEmpty);
    expect(d.acks.last, greaterThanOrEqualTo(6));

    // 诊断步骤
    final names = a.linkSteps.map((s) => '${s.name}:${s.state.name}').toList();
    expect(names, containsAll(['bootstrap:ok', 'bridge:ok', 'handshake:ok', 'tasks:ok']));
    expect(a.linkSteps.firstWhere((s) => s.name == 'bootstrap').detail, contains('第 2 次'));
    expect(a.status.value.link, LinkState.connected);

    // 打开会话：订阅 → 快照行（快照帧紧跟订阅 ack 异步到达；先于 ack 时暂存回放）
    await a.openSession('sess_new');
    final st = a.v4StateOf('sess_new');
    expect(await _until(() async => (await a.history('sess_new')).isNotEmpty), isTrue,
        reason: 'sub=${st?.subscriptionId} rows=${st?.totalRows}\n'
            '${a.debugLog().skip(a.debugLog().length - 12).join('\n')}');
    final turns = await a.history('sess_new');
    expect(turns.map((t) => t.text).toList(), ['你好', '在的']);

    // 新对话：createSession 的 sessionId 必须为 null，envelope 不带 workspace
    await a.sendMessage('', '开始吧');
    final env = d.commands.single['envelope'] as Map<String, dynamic>;
    expect(env['type'], 'createSession');
    expect(env['sessionId'], isNull);
    expect(env.containsKey('workspace'), isFalse);
    expect(env['clientId'], d.handshakes['clientId']);
    expect((env['payload'] as Map)['firstInput']['text'], '开始吧');

    await a.dispose();
  });

  test('桥降级 → 换新 bridgeSessionId/generation + recoveryId 重开 → 列表恢复', () async {
    final d = _Desktop();
    final a = await _login(d);
    expect(await _until(() async => a.linkPhase == 'ready'), isTrue);
    final firstSession = d.bridgeSessionId;
    final firstGen = d.bridgeGeneration;
    d.degrade();
    expect(await _until(() async => d.bridgeOpens.length == 2 && a.linkPhase == 'ready'), isTrue,
        reason: 'phase=${a.linkPhase} ${a.linkPhaseDetail}\n${a.debugLog().join('\n')}');
    final reopen = d.bridgeOpens.last;
    expect(reopen['bridgeSessionId'], isNot(firstSession));
    expect(reopen['bridgeGeneration'], isNot(firstGen));
    expect(reopen['recoveryId'], isNotNull);
    // 重开无需重新 bootstrap（终端归属未变）
    expect(d.bootstraps, hasLength(1));
    expect((await a.listSessions()).map((s) => s.sessionId), contains('sess_new'));
    await a.dispose();
  });

  test('sessions-index 不可用（无存活运行时）不阻塞：任务列表仍到达', () async {
    final d = _Desktop()..sessionsIndexFails = true;
    final a = await _login(d);
    expect(await _until(() async => a.linkPhase == 'ready'), isTrue,
        reason: 'phase=${a.linkPhase} ${a.linkPhaseDetail}\n${a.debugLog().join('\n')}');
    final sessions = await a.listSessions();
    expect(sessions.map((s) => s.sessionId), containsAll(['sess_new', 'sess_old']));
    expect(sessions.last.title, '旧会话'); // 索引没来，任务列表标题仍在
    expect(a.debugLog().any((l) => l.contains('sessions-index 订阅失败')), isTrue);
    await a.dispose();
  });

  test('新建对话：createSession 回接 sessionId → 自动订阅（复测 #0）', () async {
    final d = _Desktop();
    final a = await _login(d);
    expect(await _until(() async => a.linkPhase == 'ready'), isTrue);
    final sid = await a.createSessionWithText('第一句');
    expect(sid, 'sess_created',
        reason: '${a.debugLog().skip(a.debugLog().length - 10).join('\n')}');
    // §9.4 result 形状正确进入 envelope（sessionId=null、无 workspace）
    final env = d.commands.last['envelope'] as Map<String, dynamic>;
    expect(env['type'], 'createSession');
    expect(env['sessionId'], isNull);
    expect(env.containsKey('workspace'), isFalse);
    // 自动订阅：ack 到达后 subscriptionId 非空（App 端立即打开新会话的依据）
    expect(
        await _until(() async => a.v4StateOf('sess_created')?.subscriptionId != null),
        isTrue);
    await a.dispose();
  });

  test('引用上下文：sendText 携带 conversationQuotes（复测 #0 添加上下文）', () async {
    final d = _Desktop();
    final a = await _login(d);
    expect(await _until(() async => a.linkPhase == 'ready'), isTrue);
    await a.sendMessageWithQuotes('sess_new', '总结一下', [
      (text: '之前的结论是 A', senderName: 'assistant', sentAt: DateTime(2026, 12, 24)),
    ]);
    final env = d.commands.last['envelope'] as Map<String, dynamic>;
    expect(env['type'], 'sendText');
    final payload = env['payload'] as Map<String, dynamic>;
    expect(payload['text'], '总结一下');
    final quotes = payload['conversationQuotes'] as List;
    expect(quotes, hasLength(1));
    expect((quotes.first as Map)['text'], '之前的结论是 A');
    expect((quotes.first as Map)['senderName'], 'assistant');
    await a.dispose();
  });

  test('#18 项 5：editUserQuery（rewind 档）与 retryTurn 命令形状', () async {
    final d = _Desktop();
    final a = await _login(d);
    expect(await _until(() async => a.linkPhase == 'ready'), isTrue);
    await a.editUserQuery('sess_new', 12, 'ent-12', '改后的问题');
    var env = d.commands.last['envelope'] as Map<String, dynamic>;
    expect(env['type'], 'editUserQuery');
    expect((env['payload'] as Map)['target'],
        {'rowId': 12, 'entityId': 'ent-12'});
    expect((env['payload'] as Map)['newText'], '改后的问题');
    expect((env['payload'] as Map)['workspaceMode'], 'rewind');

    await a.retryTurn('sess_new', 13, 'ent-13');
    env = d.commands.last['envelope'] as Map<String, dynamic>;
    expect(env['type'], 'retryTurn');
    expect((env['payload'] as Map)['target'], {'rowId': 13, 'entityId': 'ent-13'});
    await a.dispose();
  });

  test('#18 项 4：草稿工作区识别（draft 路径与 conversation 用途）', () {
    expect(
        ZcodeAdapter.isDraftWorkspace({
          'workspacePath': r'C:' + chr92 + 'Users' + chr92 + 'syc' + chr92 +
              '.zcode' + chr92 + 'workspace' + chr92 + 'draft-abc123',
          'label': 'draft-abc123',
        }),
        isTrue,
        reason: '路径落在 .zcode\workspace\draft- 的草稿工作区');
    expect(
        ZcodeAdapter.isDraftWorkspace({
          'workspacePath': r'D:' + chr92 + 'my-project',
          'workspacePurpose': 'conversation',
        }),
        isTrue,
        reason: '桌面为临时对话开的工作区');
    expect(
        ZcodeAdapter.isDraftWorkspace({
          'workspacePath': r'D:' + chr92 + 'my-project',
          'workspacePurpose': 'project',
        }),
        isFalse);
  });
}

final chr92 = String.fromCharCode(92); // 反斜杠（避免原始串可读性陷阱）
