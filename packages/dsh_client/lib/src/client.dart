/// DshClient —— 门面：登录态管理 + Unary RPC + mux 流。
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth.dart';
import 'events.dart';
import 'launch_url.dart';
import 'models.dart';
import 'mux.dart';
import 'rpc.dart';

class DshClientConfig {
  const DshClientConfig({required this.baseUrl, this.hostHeader});
  final Uri baseUrl;

  /// 隧道场景覆盖 Host 头（远程模式预留）。
  final String? hostHeader;
}

class DshClient {
  /// [httpClient] 仅供测试注入（MockClient）；生产走默认 `http.Client`。
  DshClient({required DshClientConfig config, http.Client? httpClient})
      : rpc = DshRpc(baseUrl: config.baseUrl, client: httpClient),
        mux = DshMux(
          wsUrl: config.baseUrl
              .replace(scheme: config.baseUrl.scheme == 'https' ? 'wss' : 'ws',
                  path: '/api/remote.mux'),
          cookieHeader: '',
        );

  /// Unary 载体（cookie 挂在 header）。
  final DshRpc rpc;
  final DshMux mux;

  DshAuthSession? auth;
  DshEventReady? eventReady;

  /// $events 上的事件帧（ready 之后）。
  final _eventsController = StreamController<DshEventFrame>.broadcast();

  // 覆盖订阅句柄（dispose 时统一取消）。
  StreamSubscription<Object?>? _eventsSub;
  Stream<DshEventFrame> get events => _eventsController.stream;

  bool get hasAuth => auth != null && rpc.cookieHeader != null;

  /// 用已存 cookie 直接装配（启动恢复路径，不发登录请求）。
  void attachCookie(DshAuthSession session) {
    auth = session;
    rpc.cookieHeader = session.headerValue;
    mux.cookieHeader = session.headerValue;
  }

  /// token 登录：捕获 cookie 并装配。
  Future<void> login(DshLaunchUrl launch) async {
    final session = await loginWithToken(launch, onReject: () async {});
    attachCookie(session);
  }

  /// 建立流通道并订阅 $events。
  Future<void> connectStreams() async {
    await mux.connect();
    // $events 流必须最先开 —— 首帧即服务端 ready。
    _eventsSub = mux.open(r'$events', {'args': {}}).listen((value) {
      if (value is! Map<String, dynamic>) return;
      if (value['type'] == 'ready') {
        eventReady = DshEventReady(value);
        return;
      }
      _eventsController.add(DshEventFrame(value));
    }, onError: (Object e) {
      // 流死亡交给上层重连策略。
      _eventsController.addError(e);
    });
  }

  // ---- 会话 ----

  Future<List<DshSessionRow>> listSessions() async {
    final r = await rpc.call('session/list', {
      '_request': <String, dynamic>{},
    });
    if (!r.ok) throw DshRpcException(r.message ?? 'session/list failed',
        code: r.code, details: r.error);
    return DshSessionRow.listFromValue(r.value);
  }

  /// 冷读历史页（消息对齐，倒序游标）。
  /// schema: request{address{kind:"session",sessionId}, throughSeq(必填),
  /// beforeSeq?, maxMessages?} — throughSeq 必须不越过会话游标（asOfSeq），
  /// 否则 `past cursor` 错误。
  Future<List<DshTurn>> historyPage(String sessionId,
      {required int throughSeq, int maxMessages = 50}) async {
    final r = await rpc.call('session/page', {
      'request': {
        'address': {'kind': 'session', 'sessionId': sessionId},
        'throughSeq': throughSeq,
        'maxMessages': maxMessages,
      },
    });
    if (!r.ok) throw DshRpcException(r.message ?? 'session/page failed',
        code: r.code, details: r.error);
    final records = r.value is Map<String, dynamic>
        ? (r.value as Map<String, dynamic>)['records']
        : null;
    final out = <DshTurn>[];
    if (records is List) {
      for (final rec in records) {
        if (rec is! Map<String, dynamic>) continue;
        final ev = rec['event'];
        if (ev is! Map<String, dynamic>) continue;
        final data = ev['data'];
        if (data is! Map<String, dynamic>) continue;
        final msg = data['message'];
        if (msg is! Map<String, dynamic>) continue;
        final seq = ev['seq'] is int ? ev['seq'] as int : null;
        final blocks = msg['content'];
        final text = StringBuffer();
        final tools = <String>[];
        if (blocks is List) {
          for (final b in blocks) {
            if (b is! Map<String, dynamic>) continue;
            if (b['type'] == 'text') {
              text.write(b['text']?.toString() ?? '');
            } else if (b['type'] == 'tool-call') {
              tools.add(b['name']?.toString() ?? 'tool');
            } else if (b['type'] == 'image') {
              text.write('[image]');
            }
          }
        }
        final role = msg['role']?.toString() ?? '';
        if (role == 'user') {
          out.add(DshTurn(prompt: text.toString(), response: '', seq: seq));
        } else if (role == 'assistant') {
          final body = text.toString();
          final toolNote = tools.isEmpty ? '' : '\n[调用工具: ${tools.join(', ')}]';
          if (out.isNotEmpty && out.last.response.isEmpty && out.last.toolNames.isEmpty) {
            out[out.length - 1] =
                DshTurn(prompt: out.last.prompt, response: '$body$toolNote', seq: seq, toolNames: out.last.toolNames);
          } else {
            out.add(DshTurn(prompt: '', response: '$body$toolNote', seq: seq, toolNames: tools));
          }
        }
      }
    }
    return out;
  }

  /// 发言（mode=queue 排队 / steer 插话）。
  Future<void> prompt(String sessionId, String text,
      {bool steer = false, String? clientTimeZone}) async {
    final r = await rpc.call('session/prompt', {
      'request': {
        'requestId': DateTime.now().microsecondsSinceEpoch.toString(),
        'sessionId': sessionId,
        'mode': steer ? 'steer' : 'queue',
        'content': [
          {'type': 'text', 'text': text},
        ],
        if (clientTimeZone != null) 'clientTimeZone': clientTimeZone,
      },
    });
    if (!r.ok) {
      throw DshRpcException(r.message ?? 'session/prompt rejected',
          code: r.code, details: r.error);
    }
  }

  /// 打断当前轮（保留 pending inbox）。
  Future<void> cancel(String sessionId) async {
    final r = await rpc.call('session/cancel', {
      'request': {'sessionId': sessionId},
    });
    if (!r.ok) {
      throw DshRpcException(r.message ?? 'session/cancel failed',
          code: r.code, details: r.error);
    }
  }

  /// 跟随会话日志（增量流）—— 返回原始值流，由适配器投影为统一事件。
  /// 流载荷必须是 {args:{request:…}} 信封（与 HTTP 同构）；首帧 = snapshot 开场快照。
  Stream<Object?> followSession(String sessionId) => mux.open('session/follow', {
        'args': {
          'request': {
            'address': {'kind': 'session', 'sessionId': sessionId},
            'assistantStream': true,
          },
        },
      });

  /// Host 级实时投影流（**无参**，schema 源码级确认）：
  /// 首帧 `{type:"baseline", value:{projections:{<sessionId>:{asOfSeq, values{…}}}}}`，
  /// 其后 `{type:"projection", sessionId, key, value, seq}` 单键替换帧。
  /// values 含 title / inbox{next-turn,next-step} / todos / modelSelection / userQuestions /
  /// tokenUsage / contextPressure 等 —— 会话列表实时态由此流驱动。
  Stream<Object?> followControl() => mux.open('session/control', {'args': {}});

  /// waterfall 事件应答。
  Future<void> resolveEvent(String eventId, DshEventOutcome outcome,
      {Object? result}) async {
    final r = await rpc.call(r'$events/result', {
      'clientId': eventReady?.clientId ?? '',
      'eventId': eventId,
      'outcome': switch (outcome) {
        DshEventOutcome.result => {'kind': 'result', 'result': result},
        DshEventOutcome.next => {'kind': 'next'},
        DshEventOutcome.rejected => {'kind': 'rejected'},
      },
    });
    if (!r.ok) {
      throw DshRpcException(r.message ?? 'events/result failed',
          code: r.code, details: r.error);
    }
  }

  /// 用户问题回答（结构化批次；schema 源码级确认）：
  /// `userQuestions/answer` 参数 = `{callId, answer:{answers:[{id, selected:[label…], custom?}]}}`，
  /// 批次须对该 callId 的每个问题恰好答一次。问题清单取自
  /// `session/projections` → `values.userQuestions.active[{callId, questions[{id, question, options?, multiSelect?}], state}]`。
  Future<bool> answerUserQuestions(String callId, List<Map<String, dynamic>> answers) async {
    final r = await rpc.call('userQuestions/answer', {
      'callId': callId,
      'answer': {'answers': answers},
    });
    if (!r.ok) {
      throw DshRpcException(r.message ?? 'userQuestions/answer failed',
          code: r.code, details: r.error);
    }
    return r.value == true;
  }

  /// 模型目录（`session/modelCatalog` **无参**）。
  Future<Object?> modelCatalog() async {
    final r = await rpc.call('session/modelCatalog', {});
    if (!r.ok) throw DshRpcException(r.message ?? 'modelCatalog failed', code: r.code);
    return r.value;
  }

  /// 重命名会话。
  Future<void> renameSession(String sessionId, String title) async {
    final r = await rpc.call('session/rename', {
      'request': {'sessionId': sessionId, 'title': title},
    });
    if (!r.ok) throw DshRpcException(r.message ?? 'rename failed', code: r.code);
  }

  /// 探活：任何 HTTP 200 且 result 结构正确即视为桥可达。
  Future<bool> probe() async {
    try {
      await listSessions();
      return true;
    } catch (_) {
      return false;
    }
  }

  String describeCookieForDebug() =>
      auth == null ? '(no auth)' : '${auth!.cookieName}=${auth!.cookieValue.substring(0, 12)}…';

  Future<void> dispose() async {
    await _eventsSub?.cancel();
    await mux.dispose();
    await _eventsController.close();
    rpc.close();
  }
}

/// 轻量 JSON 逃生门（适配器投影兜底）。
Object? decodeJsonSafe(String raw) {
  try {
    return jsonDecode(raw);
  } catch (_) {
    return null;
  }
}
