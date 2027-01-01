import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../adapters/dsh_adapter.dart';

/// 待决审批（`$events` waterfall `approval/request`，docs/phase0/13 §4）。
class DshApproval {
  const DshApproval({
    required this.eventId,
    this.agentId,
    required this.toolName,
    this.callId,
    this.reason,
  });

  final String eventId;
  final String? agentId;
  final String toolName;
  final String? callId;
  final String? reason;

  String get body => (reason == null || reason!.isEmpty) ? '$toolName 请求执行一次操作' : reason!;
}

/// 进行中的助手输出（`assistant-stream` 帧聚合；最终由 durable `assistant/message` 落盘替换）。
class DshLive {
  String text = '';
  String reasoning = '';
  final Map<int, String> toolIds = {};
  final Map<int, String> toolNames = {};
  final Map<int, String> toolArgs = {};
  int? turn;
  int? step;
  bool finishing = false;

  bool get isEmpty => text.isEmpty && reasoning.isEmpty && toolIds.isEmpty;

  Map<int, (String id, String name, String args)> get tools {
    final out = <int, (String, String, String)>{};
    for (final e in toolIds.entries) {
      out[e.key] = (e.value, toolNames[e.key] ?? 'tool', toolArgs[e.key] ?? '');
    }
    return out;
  }
}

/// 一个待回答的问题批次（会话投影 `values.userQuestions.active[]`）。
class DshQuestionBatch {
  DshQuestionBatch(Map<String, dynamic> m)
      : callId = m['callId']?.toString() ?? '',
        state = m['state']?.toString() ?? 'open',
        questions = [
          for (final q in (m['questions'] is List ? m['questions'] as List : const []))
            if (q is Map<String, dynamic>) DshQuestion(q),
        ];

  final String callId;
  final String state;
  final List<DshQuestion> questions;
}

class DshQuestion {
  DshQuestion(Map<String, dynamic> m)
      : id = m['id']?.toString() ?? '',
        question = m['question']?.toString() ?? '',
        detail = m['detail']?.toString(),
        header = m['header']?.toString(),
        multiSelect = m['multiSelect'] == true,
        options = [
          for (final o in (m['options'] is List ? m['options'] as List : const []))
            if (o is Map<String, dynamic>)
              (o['label']?.toString() ?? '', o['description']?.toString()),
        ];

  final String id;
  final String question;
  final String? detail;
  final String? header;
  final bool multiSelect;
  final List<(String label, String? description)> options;
}

/// 队列里的一条待处理输入（`values.inbox.next-turn` / `next-step`）。
class DshQueueEntry {
  DshQueueEntry(Map<String, dynamic> m, this.lane)
      : id = (m['id'] ?? m['messageId'])?.toString() ?? '',
        text = _textOf(m['content']),
        source = (m['source'] as Map<String, dynamic>?)?['kind']?.toString();

  final String id;
  final String lane;
  final String text;
  final String? source;

  static String _textOf(Object? content) {
    if (content is! List) return '';
    final b = StringBuffer();
    for (final c in content) {
      if (c is Map<String, dynamic> && c['type'] == 'text') b.write(c['text']?.toString() ?? '');
    }
    return b.toString();
  }
}

/// DSH 平台 UI 状态层：会话列表 / 当前会话转录 / 投影 / 审批 / 问答 / 队列 / 后台任务。
///
/// 协议层只经 [DshClient]（parity API + mux 流），不在 UI 里拼任何端点。
/// 所有平台事件按「未知形状只记录不崩溃」的纪律防御式解析。
class DshStore extends ChangeNotifier {
  DshStore(this.adapter);

  final DshAdapter adapter;
  final List<String> debug = [];

  DshClient? get _client => adapter.client;

  DshClient? _wired;
  final List<StreamSubscription<Object?>> _subs = [];
  StreamSubscription<Object?>? _follow;
  StreamSubscription<Object?>? _control;
  StreamSubscription<Object?>? _workspace;
  bool _controlOpen = false;
  bool _workspaceOpen = false;
  bool _disposed = false;

  // ───────────── 列表 ─────────────
  List<DshSessionRow> rows = const [];
  final Map<String, Map<String, dynamic>> _values = {};
  final Map<String, bool> _running = {};
  Set<String> pinned = {};
  Set<String> archived = {};
  List<Map<String, dynamic>> workspaces = const [];

  // ───────────── 当前会话 ─────────────
  String? active;
  final List<DshLogEvent> _events = [];
  final Set<int> _seqs = {};
  DshTranscript transcript = DshTranscript(items: const [], unknown: const []);
  DshLive? live;
  int cursor = 0;
  int _minSeq = 0;
  bool hasMore = false;
  bool loadingMore = false;
  bool opening = false;
  Map<String, dynamic> values = const {};
  List<DshApproval> approvals = [];
  List<Map<String, dynamic>> jobs = const [];

  /// 定时任务（schedule/list；复测需求：做成可收起框，不再全文模拟用户输入）。
  List<Map<String, dynamic>> schedules = const [];
  bool schedulesOpen = false;
  Map<String, dynamic>? catalog;
  List<Map<String, dynamic>> presets = const [];
  List<Map<String, dynamic>> permissionPresets = const [];

  bool sending = false;
  String? notice;
  int noticeSeq = 0;

  /// 待打开的会话（时空交汇处统一搜索的深链目标；连接建立后自动打开）。
  String? pendingOpen;

  bool get connected {
    final c = _client;
    return c != null && c.hasAuth;
  }

  // ═══════════════════════════ 生命周期 ═══════════════════════════

  void attach() {
    adapter.status.addListener(_onStatus);
    _onStatus();
  }

  void _onStatus() {
    if (_disposed) return;
    final c = _client;
    if (c != null && c.hasAuth) {
      if (!identical(c, _wired)) _wire(c);
      _ensureStreams(c);
    } else if (_wired != null && (c == null || !c.hasAuth)) {
      _unwire();
    }
    notifyListeners();
  }

  void _wire(DshClient c) {
    _unwire();
    _wired = c;
    _subs.add(c.events.listen(_onEventFrame, onError: (Object e) => _log('events error: $e')));
    _ensureStreams(c);
    unawaited(() async {
      await refreshSessions();
      // 统一搜索深链：连接建立后自动进入目标会话
      final target = pendingOpen;
      if (target != null && rows.any((r) => r.sessionId == target)) {
        pendingOpen = null;
        await open(target);
      }
    }());
    unawaited(refreshCatalog());
  }

  void _ensureStreams(DshClient c) {
    if (!_controlOpen) {
      _controlOpen = true;
      _control = c.followControl().listen(_onControl, onError: (Object e) {
        _controlOpen = false;
        _log('control error: $e');
      }, onDone: () => _controlOpen = false);
    }
    if (!_workspaceOpen) {
      _workspaceOpen = true;
      _workspace = c.followWorkspace().listen(_onWorkspace, onError: (Object e) {
        _workspaceOpen = false;
        _log('workspace error: $e');
      }, onDone: () => _workspaceOpen = false);
    }
  }

  void _unwire() {
    _follow?.cancel();
    _follow = null;
    _control?.cancel();
    _control = null;
    _controlOpen = false;
    _workspace?.cancel();
    _workspace = null;
    _workspaceOpen = false;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _wired = null;
    rows = const [];
    _values.clear();
    _running.clear();
    approvals = [];
    active = null;
  }

  @override
  void dispose() {
    _disposed = true;
    adapter.status.removeListener(_onStatus);
    _unwire();
    super.dispose();
  }

  void _log(String m) {
    debug.add('${DateTime.now().toIso8601String()} $m');
    if (debug.length > 400) debug.removeRange(0, 100);
    debugPrint('[dsh] $m');
  }

  void _notify(String? ok) {
    if (_disposed) return;
    if (ok != null) {
      notice = ok;
      noticeSeq++;
    }
    notifyListeners();
  }

  /// 统一错误出口：任何动作失败都变成一条可见提示，不抛到 UI。
  Future<bool> run(Future<void> Function() op, {String? ok, String? fail}) async {
    try {
      await op();
      _notify(ok);
      return true;
    } on DshRpcException catch (e) {
      _notify('${fail ?? '操作失败'}：${e.message}');
    } catch (e) {
      _notify('${fail ?? '操作失败'}：$e');
    }
    return false;
  }

  void clearNotice() {
    notice = null;
    notifyListeners();
  }

  DshClient _need() {
    final c = _client;
    if (c == null || !c.hasAuth) throw StateError('DSH 未连接');
    return c;
  }

  // ═══════════════════════════ 连接 ═══════════════════════════

  Future<bool> connect(String address) => run(() async {
        final r = await adapter.connect(address);
        if (!r.ok) throw Exception(r.error ?? '连接失败');
      }, ok: '已连接 DSH');

  // ═══════════════════════════ 列表 ═══════════════════════════

  Future<void> refreshSessions() async {
    final c = _client;
    if (c == null || !c.hasAuth) return;
    try {
      rows = await c.listSessions();
      for (final r in rows) {
        _running[r.sessionId] = r.running;
        if (r.projectionValues.isNotEmpty) _values[r.sessionId] = r.projectionValues;
      }
      _notify(null);
    } catch (e) {
      _log('list failed: $e');
    }
  }

  bool isRunning(String id) => _running[id] ?? false;

  String titleOf(String id) {
    final v = _values[id];
    final t = v?['title'];
    if (t is String && t.isNotEmpty) return t;
    final row = rows.where((r) => r.sessionId == id).firstOrNull;
    final rt = row?.title;
    if (rt != null && rt.isNotEmpty) return rt;
    if (row?.blank ?? false) return '新对话';
    return '未命名对话';
  }

  int? asOf(String id) {
    final row = rows.where((r) => r.sessionId == id).firstOrNull;
    return row?.asOfSeq;
  }

  /// 侧栏主列表：非空白、未归档、非子智能体会话；置顶优先，其后按最近活动。
  /// 复测修复：旧实现漏掉 archived 集合过滤（归档会话仍出现在主列表）。
  List<DshSessionRow> get mainSessions {
    final list = rows
        .where((r) =>
            !r.archivedLike &&
            !archived.contains(r.sessionId) &&
            !pinned.contains(r.sessionId))
        .toList()
      ..sort((a, b) => (b.updatedAtMs ?? 0).compareTo(a.updatedAtMs ?? 0));
    final pins = rows.where((r) => pinned.contains(r.sessionId)).toList()
      ..sort((a, b) => (b.updatedAtMs ?? 0).compareTo(a.updatedAtMs ?? 0));
    return [...pins, ...list];
  }

  List<DshSessionRow> get archivedSessions {
    final list = rows.where((r) => archived.contains(r.sessionId)).toList()
      ..sort((a, b) => (b.updatedAtMs ?? 0).compareTo(a.updatedAtMs ?? 0));
    return list;
  }

  List<DshSessionRow> search(String q) {
    if (q.trim().isEmpty) return mainSessions;
    final lq = q.toLowerCase();
    return mainSessions
        .where((r) => titleOf(r.sessionId).toLowerCase().contains(lq) || (r.cwd ?? '').toLowerCase().contains(lq))
        .toList();
  }

  /// 全文搜索（`session/search`，≤20 条）→ 行；失败回退本地过滤。
  Future<List<(String sessionId, String snippet, String title)>> fullTextSearch(String q) async {
    final c = _client;
    if (c == null || q.trim().isEmpty) return const [];
    try {
      final r = await c.searchSessions(q);
      final items = r['items'];
      return [
        for (final i in (items is List ? items : const []))
          if (i is Map<String, dynamic>)
            (i['sessionId']?.toString() ?? '', i['snippet']?.toString() ?? '', titleOf(i['sessionId']?.toString() ?? '')),
      ];
    } catch (e) {
      _log('search failed: $e');
      return const [];
    }
  }

  Future<bool> createSession({String? agentPreset, String? cwd, String? workspaceId}) => run(() async {
        final v = await _need().createSession(cwd: cwd, workspaceId: workspaceId, agentPreset: agentPreset);
        final id = v['sessionId']?.toString();
        if (id == null || id.isEmpty) throw const FormatException('session/create 未返回 sessionId');
        await refreshSessions();
        await open(id);
      }, fail: '新建对话失败');

  Future<bool> rename(String id, String title) => run(() async {
        await _need().renameSession(id, title);
        await refreshSessions();
      }, ok: '已重命名', fail: '重命名失败');

  Future<bool> togglePin(String id) => run(() async {
        final c = _need();
        pinned.contains(id) ? await c.unpinSession(id) : await c.pinSession(id);
        await refreshSessions();
        await _rebaseWorkspace();
      }, fail: '置顶操作失败');

  Future<bool> archive(String id) => run(() async {
        await _need().archiveSession(id);
        archived.add(id);
        if (active == id) await close();
        await refreshSessions();
      }, ok: '已归档（可在「已归档」中恢复）', fail: '归档失败');

  Future<bool> unarchive(String id) => run(() async {
        await _need().unarchiveSession(id);
        archived.remove(id);
        await refreshSessions();
      }, ok: '已恢复到对话列表', fail: '恢复失败');

  Future<bool> fork(String id, {int? atSeq}) => run(() async {
        final nid = await _need().forkSession(id, atSeq: atSeq);
        if (nid.isEmpty) throw const FormatException('session/fork 未返回 sessionId');
        await refreshSessions();
        await open(nid);
      }, ok: '已从该处分叉出新对话', fail: '分叉失败');

  /// #18 项 5：精确分叉点（dsh-go forkPointBeforePrompt 同款）——从
  /// promptSeq-1 往回走，连续跳过「投递这条 prompt」的事件族
  /// （turn/start、step/start、system/message、agent/inbox/spliced），
  /// 返回最后一个不属于投递族的事件 seq；seq 断层或走到底 = null
  /// （历史不完整，无法精确分叉）。
  int? forkPointBeforePrompt(int promptSeq) {
    const delivering = {
      'turn/start',
      'step/start',
      'system/message',
      'agent/inbox/spliced',
    };
    var expected = promptSeq - 1;
    for (var i = _events.length - 1; i >= 0; i--) {
      final e = _events[i];
      if (e.seq >= promptSeq) continue;
      if (e.seq != expected) return null;
      expected--;
      if (!delivering.contains(e.type)) return e.seq;
    }
    return null;
  }

  /// #18 项 5：编辑后重发 / 重新回答的协议层 = 在目标用户消息**之前**
  /// fork（原对话原样保留，dsh-go 同款语义）→ 自动打开新分叉。
  /// 返回新分叉的 sessionId；文本由调用方回填/重发。
  Future<String> forkBeforeUserMessage(String sessionId, int userMsgSeq) async {
    String nid = '';
    await run(() async {
      final cut = forkPointBeforePrompt(userMsgSeq);
      if (cut == null) {
        throw StateError('找不到精确分叉点（当前历史不完整）——可先用「从此处分叉」');
      }
      nid = await _need().forkSession(sessionId, atSeq: cut);
      if (nid.isEmpty) throw const FormatException('session/fork 未返回 sessionId');
      await refreshSessions();
      await open(nid);
    }, ok: '已在新分叉中打开（原对话保留）', fail: '分叉失败');
    return nid;
  }

  // ═══════════════════════════ 当前会话 ═══════════════════════════

  Future<void> open(String sessionId) async {
    final c = _client;
    if (c == null || !c.hasAuth) return;
    if (active == sessionId && _follow != null) return;
    await close(keepActive: false);
    active = sessionId;
    _events.clear();
    _seqs.clear();
    transcript = DshTranscript(items: const [], unknown: const []);
    live = null;
    cursor = 0;
    _minSeq = 0;
    hasMore = false;
    values = _values[sessionId] ?? const {};
    approvals = approvals; // 审批是全局的，不随会话清空
    jobs = const [];
    opening = true;
    _notify(null);
    _follow = c.followSession(sessionId).listen((v) => _onFollow(sessionId, v), onError: (Object e) {
      _log('follow error: $e');
      opening = false;
      _notify(null);
    }, onDone: () {
      if (active == sessionId && _follow != null) _log('follow closed');
    });
    unawaited(refreshProjections());
    unawaited(refreshJobs());
    unawaited(refreshSchedules());
  }

  Future<void> close({bool keepActive = false}) async {
    final f = _follow;
    _follow = null;
    await f?.cancel();
    if (!keepActive) active = null;
    if (!_disposed) notifyListeners();
  }

  void _onFollow(String sessionId, Object? value) {
    if (active != sessionId || value is! Map<String, dynamic>) return;
    final type = value['type']?.toString();
    switch (type) {
      case 'snapshot':
        cursor = _toInt(value['cursor']) ?? 0;
        final recs = value['records'];
        _ingestRecords(recs is List ? recs : const []);
        hasMore = value['hasMore'] == true;
        final p = value['projections'];
        if (p is Map<String, dynamic> && p['values'] is Map<String, dynamic>) {
          values = Map<String, dynamic>.from(p['values'] as Map<String, dynamic>);
          _values[sessionId] = values;
        }
        final b = value['assistantStream'];
        if (b is Map<String, dynamic>) _ingestBaseline(b);
        opening = false;
        _log('snapshot cursor=$cursor records=${_events.length} more=$hasMore');
        _notify(null);
      case 'event':
        final ev = value['event'];
        if (ev is Map<String, dynamic>) {
          final e = DshLogEvent.fromMap(ev);
          _append(e);
          _afterDurable(e);
        }
      case 'assistant-stream':
        final f = value['frame'];
        if (f is Map<String, dynamic>) _onStreamFrame(f);
      default:
        _log('follow frame type=$type');
    }
  }

  void _ingestRecords(List recs) {
    for (final r in recs) {
      if (r is Map<String, dynamic> && r['event'] is Map<String, dynamic>) {
        _append(DshLogEvent.fromMap(r['event'] as Map<String, dynamic>));
      } else if (r is Map<String, dynamic> && r['type'] == 'event' && r['event'] is Map) {
        _append(DshLogEvent.fromMap(Map<String, dynamic>.from(r['event'] as Map)));
      }
    }
  }

  void _append(DshLogEvent e) {
    if (_seqs.contains(e.seq)) return;
    _seqs.add(e.seq);
    _events.add(e);
    if (_minSeq == 0 || e.seq < _minSeq) _minSeq = e.seq;
    _events.sort((a, b) => a.seq.compareTo(b.seq));
    transcript = buildTranscript(_events);
  }

  void _afterDurable(DshLogEvent e) {
    switch (e.type) {
      case 'assistant/message':
        // durable 落盘 → 清掉同一步的流式草稿
        live = null;
      case 'turn/start':
        _running[active!] = true;
        live = null;
        unawaited(refreshProjections());
      case 'turn/end':
        _running[active!] = false;
        live = null;
        unawaited(refreshProjections());
        unawaited(refreshJobs());
        unawaited(refreshSchedules());
      case 'job/registered' || 'job/settled':
        unawaited(refreshJobs());
      case 'session/title':
        unawaited(refreshSessions());
    }
    _notify(null);
  }

  void _ingestBaseline(Map<String, dynamic> b) {
    // 重连基线：形态未实证，只在能读出 chunk 列表时回放，否则忽略。
    final frames = b['frames'] ?? b['chunks'];
    if (frames is List) {
      final l = DshLive();
      for (final f in frames) {
        if (f is Map<String, dynamic>) _applyChunk(l, f['chunk'] ?? f);
      }
      if (!l.isEmpty) live = l;
    }
  }

  void _onStreamFrame(Map<String, dynamic> f) {
    final kind = f['type']?.toString();
    final l = live ??= DshLive();
    switch (kind) {
      case 'start':
        l
          ..text = ''
          ..reasoning = ''
          ..toolIds.clear()
          ..toolNames.clear()
          ..toolArgs.clear()
          ..turn = _toInt(f['turn'])
          ..step = _toInt(f['step'])
          ..finishing = false;
      case 'chunk':
        final chunk = f['chunk'];
        if (chunk is Map<String, dynamic>) _applyChunk(l, chunk);
      case 'end':
        l.finishing = true;
    }
    _notify(null);
  }

  void _applyChunk(DshLive l, Object? chunk) {
    if (chunk is! Map<String, dynamic>) return;
    final idx = _toInt(chunk['index']) ?? 0;
    switch (chunk['type']?.toString()) {
      case 'text-delta':
        l.text += chunk['text']?.toString() ?? '';
      case 'reasoning-delta':
        l.reasoning += chunk['text']?.toString() ?? '';
      case 'tool-call-delta':
        final id = chunk['id']?.toString();
        if (id != null && id.isNotEmpty) l.toolIds[idx] = id;
        final name = chunk['name']?.toString();
        if (name != null && name.isNotEmpty) l.toolNames[idx] = name;
        l.toolArgs[idx] = (l.toolArgs[idx] ?? '') + (chunk['argumentsDelta']?.toString() ?? '');
      case 'block-end':
        final block = chunk['block'];
        if (block is Map<String, dynamic> && block['type'] == 'tool-call') {
          final id = block['id']?.toString();
          if (id != null && id.isNotEmpty) l.toolIds[idx] = id;
          final name = block['name']?.toString();
          if (name != null && name.isNotEmpty) l.toolNames[idx] = name;
          l.toolArgs[idx] = block['arguments']?.toString() ?? l.toolArgs[idx] ?? '';
        }
    }
  }

  /// 向前翻页：throughSeq = 已加载的最小 seq - 1。
  Future<void> loadMore() async {
    final c = _client;
    final id = active;
    if (c == null || id == null || loadingMore || !hasMore || _minSeq <= 1) return;
    loadingMore = true;
    _notify(null);
    try {
      final page = await c.historyEvents(id, throughSeq: _minSeq - 1, maxMessages: 40);
      for (final e in page.events) {
        _append(DshLogEvent.fromMap(e));
      }
      hasMore = page.hasMore;
    } catch (e) {
      _log('page failed: $e');
      hasMore = false;
    }
    loadingMore = false;
    _notify(null);
  }

  Future<void> refreshProjections() async {
    final c = _client;
    final id = active;
    if (c == null || id == null) return;
    try {
      final p = await c.projections(id);
      if (p == null) return;
      final v = p['values'];
      if (v is Map<String, dynamic>) {
        if (active != id) return;
        values = Map<String, dynamic>.from(v);
        _values[id] = values;
        _notify(null);
      }
    } catch (e) {
      _log('projections failed: $e');
    }
  }

  Future<void> refreshJobs() async {
    final c = _client;
    final id = active;
    if (c == null || id == null) return;
    // job/list 是全量帧流：取首帧即当前可见任务集
    StreamSubscription<Object?>? s;
    try {
      s = c.followJobs(id).listen((v) {
        if (v is Map<String, dynamic> && v['jobs'] is List) {
          jobs = [
            for (final j in (v['jobs'] as List))
              if (j is Map<String, dynamic>) j,
          ];
          _notify(null);
        }
      }, onError: (Object e) => _log('jobs error: $e'));
      // 首帧到达后保留订阅以接收增量；离开会话时随 store 取消
      _subs.add(s);
    } catch (e) {
      _log('jobs open failed: $e');
      await s?.cancel();
    }
  }

  // ───────────── 投影读取（防御式） ─────────────

  List<DshQueueEntry> get queue {
    final inbox = values['inbox'];
    if (inbox is! Map<String, dynamic>) return const [];
    final out = <DshQueueEntry>[];
    final nextTurn = inbox['next-turn'];
    if (nextTurn is List) {
      for (final m in nextTurn) {
        if (m is Map<String, dynamic>) out.add(DshQueueEntry(m, 'next-turn'));
      }
    }
    final nextStep = inbox['next-step'];
    if (nextStep is List) {
      for (final m in nextStep) {
        if (m is Map<String, dynamic>) out.add(DshQueueEntry(m, 'next-step'));
      }
    }
    return out;
  }

  List<DshQuestionBatch> get questions {
    final uq = values['userQuestions'];
    if (uq is! Map<String, dynamic>) return const [];
    final a = uq['active'];
    if (a is! List) return const [];
    return [
      for (final b in a)
        if (b is Map<String, dynamic>) DshQuestionBatch(b),
    ];
  }

  List<Map<String, dynamic>> get todos {
    final t = values['todos'];
    if (t is! List) return const [];
    return [
      for (final x in t)
        if (x is Map<String, dynamic>) x,
    ];
  }

  /// 上下文占用（pressureTokens / contextWindow；缺 pressure 时用 surfaceTokens）。
  (int used, int max)? get contextGauge {
    final cp = values['contextPressure'];
    if (cp is! Map<String, dynamic>) return null;
    final max = _toInt(cp['contextWindow']);
    if (max == null || max <= 0) return null;
    final used = _toInt(cp['pressureTokens']) ?? _toInt(cp['surfaceTokens']) ?? 0;
    return (used, max);
  }

  /// token 累计：{input(未命中缓存), output, cacheRead, cacheWrite}。
  Map<String, int>? get tokenTotals {
    final t = values['tokenUsage'];
    if (t is! Map<String, dynamic>) return null;
    final out = <String, int>{};
    for (final k in ['uncachedInputTokens', 'outputTokens', 'cacheReadTokens', 'cacheWriteTokens']) {
      final v = _toInt(t[k]);
      if (v != null) out[k] = v;
    }
    return out.isEmpty ? null : out;
  }

  String? get currentModel {
    final sel = modelSelection;
    final m = sel['model']?.toString();
    if (m != null && m.isNotEmpty) {
      final p = sel['provider']?.toString();
      return (p == null || p.isEmpty) ? m : '$p · $m';
    }
    return transcript.model;
  }

  /// 复测 #12 活体实证：`modelSelection` 投影形状 =
  /// `{lastUsed, next:{provider, model, reasoningEffort}}` —— 选择态在
  /// **`next`** 子对象里；旧实现读顶层键永远拿到 null（选中态不回显、
  /// 思考强度 chips 全被 null 门禁隐藏）。
  Map<String, dynamic> get modelSelection {
    final ms = values['modelSelection'];
    if (ms is Map<String, dynamic>) {
      final next = ms['next'];
      if (next is Map<String, dynamic>) return next;
      return ms; // 兼容可能的旧引擎形状
    }
    return const {};
  }

  /// 当前权限预设值（投影 `permissions.currentValue`，活体实证存在）。
  String? get permissionValue {
    final p = values['permissions'];
    if (p is Map<String, dynamic>) {
      final v = p['currentValue']?.toString();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  /// 当前选中模型可用的思考强度档位（来自 catalog 该模型的
  /// reasoning.efforts[].id；活体实证 glm-5.3 = low/high/max，**没有 off**
  /// ——旧 UI 硬编码 off/low/medium/high，选 off/medium 桌面直接拒）。
  List<String> get effortOptions {
    final sel = modelSelection;
    final provider = sel['provider']?.toString();
    final model = sel['model']?.toString();
    final groups = catalog?['groups'];
    if (groups is List) {
      for (final g in groups) {
        if (g is! Map<String, dynamic>) continue;
        if (provider != null && provider.isNotEmpty && g['id']?.toString() != provider) {
          continue;
        }
        final models = g['models'];
        if (models is! List) continue;
        for (final m in models) {
          if (m is! Map<String, dynamic>) continue;
          if (model != null && model.isNotEmpty && m['id']?.toString() != model) {
            continue;
          }
          final r = m['reasoning'];
          if (r is Map<String, dynamic>) {
            final efforts = r['efforts'];
            if (efforts is List) {
              final ids = [
                for (final e in efforts)
                  if (e is Map<String, dynamic> && e['id']?.toString().isNotEmpty == true)
                    e['id'].toString(),
              ];
              if (ids.isNotEmpty) return ids;
            }
          }
          return const [];
        }
      }
    }
    return const [];
  }

  /// 应用权限预设（活体实证：`/permission <value>` 走 commands/execute，
  /// **agentId 必填**；成功后投影 permissions.currentValue 立即翻转）。
  Future<bool> applyPermissionPreset(String value) => run(() async {
        final id = active;
        if (id == null) throw const FormatException('没有打开的会话');
        await _need().commandsExecute('/permission $value', agentId: id);
        await refreshProjections();
      }, ok: '已应用权限预设 $value', fail: '应用权限预设失败');

  String? get activeCwd {
    final wd = values['workingDirectory'];
    if (wd is String && wd.isNotEmpty) return wd;
    final row = rows.where((r) => r.sessionId == active).firstOrNull;
    return row?.cwd;
  }

  bool get activeRunning => active != null && isRunning(active!);

  // ───────────── Host 级投影流 / 工作区流 ─────────────

  void _onControl(Object? v) {
    if (v is! Map<String, dynamic>) return;
    switch (v['type']?.toString()) {
      case 'baseline':
        final value = v['value'];
        final projections = value is Map<String, dynamic> ? value['projections'] : null;
        if (projections is Map<String, dynamic>) {
          for (final e in projections.entries) {
            final b = e.value;
            if (b is Map<String, dynamic> && b['values'] is Map<String, dynamic>) {
              final vals = b['values'] as Map<String, dynamic>;
              _values[e.key] = Map<String, dynamic>.from(vals);
              _syncSessionMeta(e.key, vals);
            }
          }
        }
      case 'projection':
        final sid = v['sessionId']?.toString();
        final key = v['key']?.toString();
        if (sid == null || key == null) return;
        (_values[sid] ??= {})[key] = v['value'];
        _syncSessionMeta(sid, _values[sid]!);
        if (sid == active) values = _values[sid]!;
      default:
        _log('control frame ${v['type']}');
    }
    _notify(null);
  }

  void _syncSessionMeta(String sid, Map<String, dynamic> vals) {
    final sm = vals['sessionListMetadata'];
    if (sm is Map<String, dynamic> && sm['blank'] == true) {
      // 空白会话：侧栏不展示
    }
  }

  void _onWorkspace(Object? v) {
    if (v is! Map<String, dynamic>) return;
    final type = v['type']?.toString();
    final value = v['value'];
    if ((type == 'baseline' || type == 'replace') && value is Map<String, dynamic>) {
      workspaces = [
        for (final w in (value['items'] is List ? value['items'] as List : const []))
          if (w is Map<String, dynamic>) w,
      ];
      archived = {
        for (final a in (value['archivedSessionIds'] is List ? value['archivedSessionIds'] as List : const [])) a.toString(),
      };
      pinned = {
        for (final a in (value['pinnedSessionIds'] is List ? value['pinnedSessionIds'] as List : const [])) a.toString(),
      };
      _notify(null);
      return;
    }
    if (type == 'upsert' && value is Map<String, dynamic>) {
      workspaces = [
        for (final w in workspaces)
          if (w['workspaceId'] != value['workspaceId']) w,
        value,
      ];
    } else if (type == 'remove' && value != null) {
      workspaces = [
        for (final w in workspaces)
          if (w['workspaceId']?.toString() != value.toString()) w,
      ];
    }
  }

  /// 置顶/归档集合可能只随工作区流变化：主动重读一次基线。
  Future<void> _rebaseWorkspace() async {
    final c = _client;
    if (c == null) return;
    try {
      final v = await c.mux.openFirst('workspace/follow', {'args': {}}).timeout(const Duration(seconds: 6));
      _onWorkspace(v);
      await c.mux.open('workspace/follow', {'args': {}}).listen((_) {}).cancel();
    } catch (_) {}
  }

  // ───────────── `$events` ─────────────

  void _onEventFrame(DshEventFrame f) {
    switch (f.type) {
      case 'waterfall':
        final ev = f.event ?? '';
        final req = f.request ?? const {};
        if (ev == 'approval/request' || ev.contains('approval')) {
          approvals = [
            ...approvals.where((a) => a.eventId != f.eventId),
            DshApproval(
              eventId: f.eventId ?? '',
              agentId: f.agentId,
              toolName: req['toolName']?.toString() ?? 'tool',
              callId: req['callId']?.toString(),
              reason: (req['displayReason'] is Map<String, dynamic>
                      ? ((req['displayReason'] as Map<String, dynamic>)['zh'] ?? (req['displayReason'] as Map<String, dynamic>)['en'])
                      : req['reason'])
                  ?.toString(),
            ),
          ];
          _notify(null);
        } else if (ev.contains('question')) {
          unawaited(refreshProjections());
          _notify('Agent 提了一个问题，等你回答');
        } else {
          _log('waterfall $ev (delegating)');
          // 不认识的 waterfall：交还给下一个监听者，不吞事件
          unawaited(_next(f.eventId));
        }
      case 'cancel':
        approvals = [for (final a in approvals) if (a.eventId != f.eventId) a];
        _notify(null);
      case 'emit':
        _onEmit(f.event ?? '', f.args);
      case 'ready':
        break;
      default:
        _log('event frame ${f.type}');
    }
  }

  Future<void> _next(String? eventId) async {
    final c = _client;
    if (c == null || eventId == null) return;
    try {
      await c.resolveEvent(eventId, DshEventOutcome.next);
    } catch (e) {
      _log('delegate failed: $e');
    }
  }

  void _onEmit(String event, List<Object?>? args) {
    if (!event.startsWith('api-session/')) {
      _log('emit $event');
      return;
    }
    switch (event) {
      case 'api-session/status':
        final sid = args?[0]?.toString();
        if (sid != null) {
          _running[sid] = args![1] == true;
          final row = rows.where((r) => r.sessionId == sid).firstOrNull;
          if (row != null) {
            rows = [
              for (final r in rows)
                if (r.sessionId == sid) _copyRunning(row, args[1] == true) else r,
            ];
          }
        }
      case 'api-session/added':
        unawaited(refreshSessions());
      case 'api-session/removed':
        final sid = args?[0]?.toString();
        if (sid != null) {
          rows = [for (final r in rows) if (r.sessionId != sid) r];
          if (active == sid) unawaited(close());
        }
      case 'api-session/activity':
        final sid = args?[0]?.toString();
        final at = _toInt(args?[1]);
        if (sid != null && at != null) {
          rows = [
            for (final r in rows)
              if (r.sessionId == sid) _copyUpdated(r, at) else r,
          ];
        }
      case 'api-session/error':
        final sid = args?[0]?.toString();
        final msg = args?[1]?.toString();
        if (msg != null && (sid == null || sid == active)) _notify('DSH：$msg');
    }
    _notify(null);
  }

  DshSessionRow _copyRunning(DshSessionRow r, bool running) => DshSessionRow({
        'sessionId': r.sessionId,
        'updatedAt': r.updatedAtMs,
        'running': running,
        'blank': r.blank,
        'agentAvailable': r.agentAvailable,
        'cwd': r.cwd,
        'parentSessionId': r.parentSessionId,
        'projections': {'values': r.projectionValues, 'asOfSeq': r.asOfSeq},
      });

  DshSessionRow _copyUpdated(DshSessionRow r, int at) => DshSessionRow({
        'sessionId': r.sessionId,
        'updatedAt': at,
        'running': r.running,
        'blank': r.blank,
        'agentAvailable': r.agentAvailable,
        'cwd': r.cwd,
        'parentSessionId': r.parentSessionId,
        'projections': {'values': r.projectionValues, 'asOfSeq': r.asOfSeq},
      });

  // ═══════════════════════════ 动作 ═══════════════════════════

  Future<bool> decideApproval(DshApproval a, {required bool allow}) => run(() async {
        await _need().resolveEvent(a.eventId, DshEventOutcome.result, result: allow ? 'allowed-once' : 'rejected');
        approvals = [for (final x in approvals) if (x.eventId != a.eventId) x];
      }, ok: allow ? '已允许一次' : '已拒绝', fail: '审批发送失败');

  /// 发送：[content] 为 content 块；[steer] = 插话到最近一步，否则排队到下一轮。
  Future<bool> prompt(List<Map<String, dynamic>> content, {bool steer = false}) => run(() async {
        final id = active;
        if (id == null) throw StateError('未打开对话');
        sending = true;
        notifyListeners();
        try {
          await _need().promptWithContent(id, content, steer: steer);
        } finally {
          sending = false;
        }
      }, fail: '发送失败');

  Future<bool> cancel() => run(() async {
        final id = active;
        if (id != null) await _need().cancel(id);
      }, ok: '已打断本轮（排队消息保留）', fail: '打断失败');

  Future<bool> queueEdit(DshQueueEntry e, String text) => run(() async {
        await _need().updateQueue(active!, e.id, editContent: [
          {'type': 'text', 'text': text},
        ]);
        await refreshProjections();
      }, ok: '已修改排队消息', fail: '修改失败');

  Future<bool> queueRemove(DshQueueEntry e) => run(() async {
        await _need().updateQueue(active!, e.id, remove: true);
        await refreshProjections();
  }, ok: '已移出队列', fail: '移除失败');

  Future<bool> queueSteer(DshQueueEntry e) => run(() async {
        await _need().updateQueue(active!, e.id, steer: true);
    await refreshProjections();
  }, ok: '已插话到当前步骤', fail: '插话失败');

  Future<bool> answerQuestions(DshQuestionBatch b, List<Map<String, dynamic>> answers) => run(() async {
        final ok = await _need().answerUserQuestions(b.callId, answers);
        if (!ok) throw const FormatException('回答未被接受（问题可能已过期）');
        await refreshProjections();
      }, ok: '已回答', fail: '回答失败');

  Future<bool> selectModel({required String provider, required String model, String? effort}) => run(() async {
        final id = active;
        if (id == null) return;
        await _need().selectModel(id, provider: provider, model: model, reasoningEffort: effort);
        await refreshProjections();
      }, ok: '已切换模型', fail: '切换模型失败');

  Future<void> refreshCatalog() async {
    final c = _client;
    if (c == null) return;
    try {
      catalog = await c.modelCatalogOf();
      final p = await c.agentPresetsList();
      final list = p['presets'];
      presets = [
        for (final x in (list is List ? list : const []))
          if (x is Map<String, dynamic>) x,
      ];
      final pp = await c.permissionPresetsCatalog();
      permissionPresets = [
        for (final x in (pp['options'] is List ? pp['options'] as List : const []))
          if (x is Map<String, dynamic>) x,
      ];
      _notify(null);
    } catch (e) {
      _log('catalog failed: $e');
    }
  }

  Future<bool> feedback(String messageId, {required bool positive, String? note, String? version}) =>
      run(() async {
        final id = active;
        if (id == null) return;
        await _need().putMessageFeedback(id, messageId, positive: positive, note: note, version: version);
      }, ok: positive ? '已点赞' : '已点踩', fail: '反馈失败');

  /// 定时任务：schedule/list（复测 #9）。
  Future<void> refreshSchedules() async {
    final c = _client;
    final id = active;
    if (c == null || id == null || !c.hasAuth) {
      schedules = const [];
      return;
    }
    try {
      final rows = await c.scheduleList(id);
      schedules = [
        for (final r in rows)
          if (r is Map<String, dynamic>) r,
      ];
      _notify(null);
    } catch (e) {
      _log('schedule/list failed: $e');
      schedules = const [];
    }
  }

  Future<bool> deleteSchedule(String id) => run(() async {
        final sid = active;
        if (sid == null) return;
        await _need().scheduleDelete(sid, id);
        await refreshSchedules();
      }, ok: '已删除定时任务', fail: '删除定时任务失败');

  void toggleSchedulesOpen() {
    schedulesOpen = !schedulesOpen;
    _notify(null);
  }

  Future<bool> killJob(String jobId) => run(() async {
        await _need().killJob(active!, jobId);
        await refreshJobs();
      }, ok: '已终止后台任务', fail: '终止失败');

  /// 上传附件 → 成功返回服务端回执（含 receiptId，prompt 时作为 file 块引用）。
  /// receiptId 绑定**接收 Agent 作用域**——必须以将要 prompt 的活跃会话
  /// 作为上传目标（engine：`fileUploads/upload` 的 agentId 即该会话）。
  Future<Map<String, dynamic>?> uploadFile(String name, Uint8List bytes) async {
    try {
      final id = active;
      if (id == null) throw StateError('未打开对话（附件必须绑定会话上传）');
      return await _need().uploadFile(bytes, sessionId: id, name: name);
    } catch (e) {
      _notify('上传失败：$e');
      return null;
    }
  }

  @override
  String toString() => 'DshStore(active: $active, rows: ${rows.length}, approvals: ${approvals.length})';
}

extension on DshSessionRow {
  /// 空白会话 / 子智能体会话不进主列表。
  bool get archivedLike => blank || parentSessionId != null;
}

int? _toInt(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
