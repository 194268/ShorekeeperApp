import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Antigravity 连接器客户端（复测 #11 引入；#16 重写为完整会话层；
/// #17 补全功能面——模型/思考/模式选择、文件上传、会话标题、用量）。
///
/// 协议与边界见 docs/phase0/14-antigravity-remote-research.md §6 +
/// tooling/agy_connector.js 头注释（逐帧对齐）：
/// - PC 侧必须有一个薄连接器（封装 `agy acp` ACP/stdio）——这是唯一硬边界，
///   App 无法在 PC 上启动进程；
/// - App ↔ 连接器 = Tailscale/LAN 上的 WebSocket + 首帧 token 鉴权；
/// - 会话持久化由 Antigravity 原生提供（session/load 重放），无需 tmux。
///
/// #17：
/// - **固定 token**：PC 端 token 持久化于 `~/.shorekeeper/agy-connector.json`，
///   PC 重启后不变——App 存档 token 自动重连即可，不再出现「重输」常态
///   （auth_denied 仅在显式 --rotate-token 或手改文件后出现，仍显式提示）。
/// - **config options（模型/思考/模式）**：session/new|load 响应与
///   session/update 的 config_option_update / current_mode_update 转发为
///   `session_state` 帧 → [configOf]/[modesOf]；`setConfig()` 发
///   session/set_config_option（category = model|model_config|thought_level|
///   mode 的 ACP 标准选项）。Agent 未声明时为空 → UI 明示「ACP 未暴露」。
/// - **文件上传**：`sendPrompt(attachments:)` → prompt 帧 attachments
///   [{name,mime,b64}] → 连接器翻成 ACP 内容块（图片 image / 其余 resource）。
/// - **会话标题**：session_info_update → `session_title` 帧实时改列表标题。
/// - **用量**：usage_update（上下文 token）与 agy usage 轮询并存。
class AgyConnectorClient extends ChangeNotifier {
  AgyConnectorClient();

  /// 连接状态。
  ConnectorState state = ConnectorState.idle;
  String? _error;
  String? get error => _error;

  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;

  // —— 可选 AES-256-GCM（连接器 --secret 对应；密钥 = SHA-256("shorekeeper-agy:"+secret)）——
  static final AesGcm _aes = AesGcm.with256bits();
  SecretKey? _encKey;

  // —— 持久化：URL（shared_preferences 明文）+ token/secret（注入的加密存储）——
  static const _prefsUrlKey = 'agy.connector.url';

  /// 持久化读出的配置（UI 预填）。token 失效被拒后自动清空。
  String savedUrl = '';
  String savedToken = '';
  String savedSecret = '';

  /// 注入的加密存储（AG Shell / 适配器 init 时接线；空则跳过持久化——测试环境）。
  Future<String?> Function(String key)? secretReader;
  Future<void> Function(String key, String value)? secretWriter;
  Future<void> Function(String key)? secretDeleter;

  /// 会话列表（连接器 list 投影；SessionInfo 形状）。
  List<AgySession> sessions = const [];

  /// 当前打开的会话（prompt 输入行的目标；侧栏高亮同源）。
  String? activeSessionId;

  /// 转录：sessionId → 累积 turn 序列（含历史重放与实时流）。
  final Map<String, List<AgyTurn>> _transcripts = {};
  List<AgyTurn> transcriptOf(String sessionId) =>
      _transcripts[sessionId] ?? const [];

  /// 正在加载历史（open 已发、history_end 未到）。
  final Set<String> _loadingHistory = {};
  bool isHistoryLoading(String sessionId) =>
      _loadingHistory.contains(sessionId);

  /// #18：等待回复（prompt 已发、agent 侧尚无任何输出帧）。这是「发送后
  /// 界面毫无动静」的补洞——awaiting 期间 UI 显示「正在回复…·N 秒」并把
  /// 发送钮切到打断。turn 帧（user 回显除外）/ turn_state / turn_end /
  /// history_end / error 都会收束它；另有 180s 兜底定时（帧丢失自愈）。
  final Map<String, Timer> _awaiting = {};

  /// 等待起点（UI 显示「已等待 N 秒」）。
  final Map<String, DateTime> _awaitingSince = {};

  bool isAwaitingReply(String sessionId) => _awaiting.containsKey(sessionId);

  DateTime? awaitingSince(String sessionId) => _awaitingSince[sessionId];

  void _markAwaiting(String sessionId) {
    if (sessionId.isEmpty || !connected) return;
    _awaiting[sessionId]?.cancel();
    _awaitingSince[sessionId] = DateTime.now();
    _awaiting[sessionId] = Timer(const Duration(seconds: 180), () {
      if (_awaiting.remove(sessionId) != null) {
        _awaitingSince.remove(sessionId);
        _appendTurn(sessionId, 'system',
            '（已等待 180 秒仍无回复——PC 连接器或 agent 无响应，可重试或检查 PC 侧）');
        notifyListeners();
      }
    });
  }

  void _clearAwaiting(String sessionId) {
    _awaiting.remove(sessionId)?.cancel();
    _awaitingSince.remove(sessionId);
  }

  /// 该会话是否正在流式回复（有 streaming turn）。
  bool isStreaming(String sessionId) =>
      transcriptOf(sessionId).any((t) => t.streaming);

  /// 待审批。
  final List<AgyApproval> approvals = [];

  /// 会话态（#17）：sessionId → 模式与 config options（模型/思考/模式）。
  final Map<String, AgyModeState> _modes = {};
  final Map<String, List<AgyConfigOption>> _configOptions = {};
  AgyModeState? modesOf(String sessionId) => _modes[sessionId];
  List<AgyConfigOption> configOf(String sessionId) =>
      _configOptions[sessionId] ?? const [];

  /// 额度/用量：agy usage 轮询（百分比）+ usage_update（上下文 token）。
  ({int fiveHourPct, int weekPct})? usage;
  ({int used, int size})? contextTokens;

  /// 附件上限（App 侧预检；连接器侧同样有翻译边界）。
  static const maxAttachments = 4;
  static const maxAttachmentBytes = 8 * 1024 * 1024;

  bool get connected => state == ConnectorState.ready;

  // ---------- 持久化 ----------

  /// 启动时读回已保存配置（URL/token/secret）；UI 侧预填并可自动重连。
  Future<void> loadSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      savedUrl = prefs.getString(_prefsUrlKey) ?? '';
    } catch (_) {
      savedUrl = '';
    }
    final r = secretReader, w = secretWriter;
    if (r != null) {
      try {
        savedToken = await r('token') ?? '';
        savedSecret = await r('secret') ?? '';
      } catch (_) {}
    }
    if (w == null && savedUrl.isEmpty) return;
    notifyListeners();
  }

  Future<void> _persistConfig(String url, String token, String secret) async {
    savedUrl = url.trim();
    savedToken = token.trim();
    if (secret.trim().isNotEmpty) savedSecret = secret.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsUrlKey, savedUrl);
    } catch (_) {}
    final w = secretWriter;
    if (w != null) {
      try {
        await w('token', savedToken);
        if (savedSecret.isNotEmpty) await w('secret', savedSecret);
      } catch (_) {}
    }
    notifyListeners();
  }

  /// PC 端 token 被拒（--rotate-token / 手改文件）——擦除存储的 token，
  /// 回到「重新输入」态（固定 token 时代这是显式吊销事件，不是常态）。
  Future<void> _wipeToken() async {
    savedToken = '';
    final d = secretDeleter;
    if (d != null) {
      try {
        await d('token');
      } catch (_) {}
    }
  }

  // ---------- 连接 ----------

  /// 连接（8s 硬超时；网络探针纪律）。
  ///
  /// [secret] = 连接器 `--secret` 启用的 AES-256-GCM 口令（可选）。
  /// 连接成功即持久化 URL/token/secret（token 被拒时自动擦除）。
  Future<void> connect(String url, String token, {String? secret}) async {
    await disconnect();
    _error = null;
    final u = Uri.tryParse(url.trim());
    if (u == null || !u.hasScheme) {
      _error = 'URL 无法解析（例：ws://100.x.x.x:9471/agy）';
      notifyListeners();
      return;
    }
    if (secret != null && secret.trim().isNotEmpty) {
      final digest = sha256.convert(utf8.encode('shorekeeper-agy:${secret.trim()}'));
      _encKey = SecretKey(Uint8List.fromList(digest.bytes));
    } else {
      _encKey = null;
    }
    state = ConnectorState.connecting;
    notifyListeners();
    try {
      final wsUrl = u.replace(
          scheme: u.scheme.startsWith('ws') ? u.scheme : 'ws',
          path: u.path.isEmpty ? '/agy' : u.path);
      final ws = await WebSocket.connect(wsUrl.toString())
          .timeout(const Duration(seconds: 8));
      _ws = ws;
      // 鉴权帧：加密通道开启时同样加密（连接器拒收明文帧）
      final authFrame = {'type': 'auth', 'token': token.trim()};
      if (_encKey != null) {
        _encrypt(authFrame).then((enc) {
          if (_ws != null) _ws!.add(enc);
        }).catchError((Object _) {});
      } else {
        ws.add(jsonEncode(authFrame));
      }
      _sub = ws.listen((data) => _onFrame(data.toString()), onDone: () {
        if (state == ConnectorState.ready) {
          state = ConnectorState.idle;
          _error = '连接已断开（PC 端连接器可能已退出或重启）';
          notifyListeners();
        }
      }, onError: (Object e) {
        state = ConnectorState.idle;
        _error = '连接错误：$e';
        notifyListeners();
      });
      // 鉴权超时
      Timer(const Duration(seconds: 8), () {
        if (state == ConnectorState.connecting) {
          _error = '鉴权超时（连接器未回 auth_ok）';
          state = ConnectorState.idle;
          notifyListeners();
        }
      });
    } catch (e) {
      state = ConnectorState.idle;
      _error = '连接失败：$e（需 PC 侧连接器 + 可达网络）';
      notifyListeners();
      return;
    }
    // 走到鉴权阶段即持久化（auth_ok 前落盘；被拒会在 _onFrame 擦除 token）
    await _persistConfig(url, token, secret ?? savedSecret);
  }

  /// 自动重连（存档齐全时；适配器 restoreOnBoot / 回前台调用）。
  Future<bool> reconnectIfSaved() async {
    if (savedUrl.isEmpty || savedToken.isEmpty) return false;
    await connect(savedUrl, savedToken, secret: savedSecret);
    return connected;
  }

  Future<void> disconnect() async {
    _sub?.cancel();
    _sub = null;
    await _ws?.close();
    _ws = null;
    if (state != ConnectorState.idle) {
      state = ConnectorState.idle;
      notifyListeners();
    }
  }

  void _send(Map<String, dynamic> frame) {
    final ws = _ws;
    if (ws == null || state != ConnectorState.ready) return;
    final key = _encKey;
    if (key != null) {
      // 加密通道：所有帧（含 auth）都走 AES-256-GCM（连接器对明文帧拒收）
      _encrypt(frame).then((enc) {
        if (_ws != null) _ws!.add(enc);
      }).catchError((Object _) {});
      return;
    }
    ws.add(jsonEncode(frame));
  }

  Future<String> _encrypt(Map<String, dynamic> frame) async {
    final key = _encKey!;
    final box = await _aes.encrypt(utf8.encode(jsonEncode(frame)), secretKey: key);
    return jsonEncode({
      'type': 'enc',
      'iv': base64Encode(box.nonce),
      'tag': base64Encode(box.mac.bytes),
      'data': base64Encode(box.cipherText),
    });
  }

  /// `enc` 帧 → 明文帧（未启用加密/解密失败返回 null）。
  Future<Map<String, dynamic>?> _unwrap(Map<String, dynamic> j) async {
    if (j['type'] != 'enc') return j;
    final key = _encKey;
    if (key == null) {
      _error = '连接器要求加密（--secret）——请填入相同的 secret 后重连';
      notifyListeners();
      return null;
    }
    try {
      final clear = await _aes.decrypt(
        SecretBox(
          base64Decode(j['data'].toString()),
          nonce: base64Decode(j['iv'].toString()),
          mac: Mac(base64Decode(j['tag'].toString())),
        ),
        secretKey: key,
      );
      final decoded = jsonDecode(utf8.decode(clear));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null; // secret 不匹配 / 帧损坏：静默丢帧（连接器日志可见）
    }
  }

  // ---------- 出站 ----------

  /// 刷新会话列表。
  void refreshSessions() => _send({'type': 'list'});

  /// 打开会话（session/load 历史重放 → turn 帧 + session_state + history_end）。
  void openSession(String sessionId) {
    activeSessionId = sessionId;
    _transcripts.putIfAbsent(sessionId, () => []);
    _loadingHistory.add(sessionId);
    _send({'type': 'open', 'sessionId': sessionId});
    notifyListeners();
  }

  /// 新会话（session/new → session_new 回帧切 active）。
  void newSession() => _send({'type': 'new'});

  /// 发言（#17：可带附件 → 连接器翻 ACP 内容块；#18：发送即进入
  /// 「等待回复」态——连接器同帧回显 user turn，UI 立现自己发的消息）。
  void sendPrompt(String sessionId, String text,
      {List<AgyPendingAttachment>? attachments}) {
    _markAwaiting(sessionId);
    _send({
      'type': 'prompt',
      'sessionId': sessionId,
      'text': text,
      if (attachments != null && attachments.isNotEmpty)
        'attachments': [
          for (final a in attachments)
            {
              'name': a.name,
              'mime': a.mime,
              'b64': base64Encode(a.bytes),
            },
        ],
    });
    notifyListeners();
  }

  /// 打断。
  void interrupt(String sessionId) =>
      _send({'type': 'interrupt', 'sessionId': sessionId});

  /// 审批应答。
  void answerApproval(String id, String optionId) =>
      _send({'type': 'approval_answer', 'id': id, 'optionId': optionId});

  /// 执行模式切换（ACP session/set_mode；modesOf 可用时 UI 可枚举）。
  void setMode(String sessionId, String modeId) =>
      _send({'type': 'set_mode', 'sessionId': sessionId, 'mode': modeId});

  /// 会话配置切换（#17：ACP session/set_config_option——模型 / 思考 /
  /// 模式类标准选项；布尔选项传 boolean: true）。
  void setConfig(String sessionId, String configId, Object value,
      {bool isBoolean = false}) {
    _send({
      'type': 'set_config',
      'sessionId': sessionId,
      'configId': configId,
      'value': value,
      if (isBoolean) 'boolean': true,
    });
  }

  // ---------- 入站 ----------

  /// turn 帧并入转录：同类且仍在流式 → 追加；否则新开一条。
  void _appendTurn(String sid, String kind, String text) {
    if (text.isEmpty && kind != 'step') return;
    final list = _transcripts.putIfAbsent(sid, () => []);
    if (list.isNotEmpty) {
      final last = list.last;
      if (last.kind == kind &&
          last.streaming &&
          kind != 'step' &&
          kind != 'system') {
        last.text += text;
        return;
      }
    }
    list.add(AgyTurn(kind: kind, text: text, streaming: kind != 'step'));
  }

  void _endTurns(String sid) {
    final list = _transcripts[sid];
    if (list == null) return;
    for (final t in list) {
      t.streaming = false;
    }
  }

  void _onFrame(String data) async {
    Map<String, dynamic> j;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) return;
      j = decoded;
    } catch (_) {
      return;
    }
    final frame = await _unwrap(j);
    if (frame == null) return;
    switch (frame['type']) {
      case 'auth_ok':
        state = ConnectorState.ready;
        refreshSessions();
      case 'auth_denied':
        // PC 端 token 被拒（--rotate-token / 手改文件）→ 显式「重新输入」态
        // + 擦除存储（固定 token 时代这是显式吊销事件，不是常态）。
        state = ConnectorState.needsAuth;
        _error = 'token 被拒——PC 端可能执行过 --rotate-token 吊销，'
            '请在 PC 控制台取当前 token 重新输入';
        await _wipeToken();
      case 'sessions':
        sessions = [
          if (frame['items'] is List)
            for (final s in frame['items'] as List)
              if (s is Map) AgySession.fromMap(Map<String, dynamic>.from(s)),
        ];
      case 'session_new':
        final sid = frame['sessionId']?.toString() ?? '';
        if (sid.isNotEmpty) {
          _transcripts[sid] = [];
          activeSessionId = sid;
          refreshSessions();
        }
      case 'turn':
        final sid = frame['sessionId']?.toString() ?? '';
        final kind = frame['kind']?.toString() ?? 'text';
        // #18：agent 侧第一帧（text/thinking/step/system）收束「等待回复」；
        // user 回显帧不收束（它是连接器对 prompt 的即时回显）。
        if (kind != 'user') _clearAwaiting(sid);
        _appendTurn(sid, kind, frame['text']?.toString() ?? '');
      case 'turn_state':
        // #18：waiting→streaming→idle（连接器按 ACP 输出推进）。
        final sid = frame['sessionId']?.toString() ?? '';
        final st = frame['state']?.toString() ?? '';
        if (st == 'waiting') {
          _markAwaiting(sid);
        } else {
          _clearAwaiting(sid);
        }
      case 'turn_end':
        final sid = frame['sessionId']?.toString() ?? '';
        _endTurns(sid);
        _clearAwaiting(sid);
      case 'history_end':
        final sid = frame['sessionId']?.toString() ?? '';
        _endTurns(sid);
        _clearAwaiting(sid);
        _loadingHistory.remove(sid);
      case 'session_state':
        // #17：modes + configOptions（session/new|load 响应 / update 转发）。
        final sid = frame['sessionId']?.toString() ?? '';
        if (sid.isEmpty) break;
        if (frame['modes'] is Map) {
          final m = Map<String, dynamic>.from(frame['modes'] as Map);
          _modes[sid] = AgyModeState(
            currentModeId: m['currentModeId']?.toString() ?? '',
            availableModes: [
              for (final x in (m['availableModes'] as List? ?? const []))
                if (x is Map)
                  AgyModeOption(
                    id: x['id']?.toString() ?? '',
                    name: x['name']?.toString() ?? x['id']?.toString() ?? '',
                    description: x['description']?.toString(),
                  ),
            ],
          );
        }
        if (frame['configOptions'] is List) {
          _configOptions[sid] = [
            for (final x in frame['configOptions'] as List)
              if (x is Map) AgyConfigOption.fromMap(Map<String, dynamic>.from(x)),
          ];
        }
      case 'session_title':
        // #17：session_info_update → 列表标题实时刷新。
        final sid = frame['sessionId']?.toString() ?? '';
        final title = frame['title']?.toString() ?? '';
        if (sid.isEmpty || title.isEmpty) break;
        sessions = [
          for (final s in sessions)
            if (s.id == sid)
              AgySession(id: s.id, title: title, cwd: s.cwd, updatedAt: s.updatedAt)
            else
              s,
        ];
      case 'error':
        final code = frame['code']?.toString() ?? '';
        final msg = frame['message']?.toString() ?? '';
        _error = '连接器错误（$code）：$msg';
        // #18：错误帧也收束等待态，并落进当前会话转录（纯状态字段只在
        // 卡片上闪一下，对话区可见才能「明确显示错误原因」）。
        final esid = activeSessionId;
        if (esid != null && esid.isNotEmpty) {
          _clearAwaiting(esid);
          _appendTurn(esid, 'system', '（连接器错误：$msg）');
        }
      case 'approval':
        approvals.add(AgyApproval(
          id: frame['id']?.toString() ?? '',
          title: frame['title']?.toString() ?? '请求批准',
          body: frame['body']?.toString() ?? '',
          options: [
            if (frame['options'] is List)
              for (final o in frame['options'] as List)
                if (o is Map)
                  AgyOption(
                    id: o['id']?.toString() ?? '',
                    label: o['label']?.toString() ?? o['id']?.toString() ?? '',
                  ),
          ],
        ));
      case 'approval_done':
        approvals.removeWhere((a) => a.id == frame['id']?.toString());
      case 'usage':
        final f = (frame['fiveHourPct'] as num?)?.toInt();
        final w = (frame['weekPct'] as num?)?.toInt();
        if (f != null && w != null) usage = (fiveHourPct: f, weekPct: w);
        final used = (frame['tokensUsed'] as num?)?.toInt();
        final size = (frame['tokensSize'] as num?)?.toInt();
        if (used != null && size != null && size > 0) {
          contextTokens = (used: used, size: size);
        }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    for (final t in _awaiting.values) {
      t.cancel();
    }
    _awaiting.clear();
    _sub?.cancel();
    _ws?.close();
    super.dispose();
  }
}

enum ConnectorState { idle, connecting, ready, needsAuth }

/// 转录单条：kind = user | text | thinking | step | system。
class AgyTurn {
  AgyTurn({required this.kind, required this.text, this.streaming = false});

  final String kind;
  String text;
  bool streaming;
}

/// 会话列表项（ACP SessionInfo 投影；连接器已把 updatedAt 归一为毫秒）。
class AgySession {
  AgySession({
    required this.id,
    required this.title,
    this.cwd = '',
    this.updatedAt,
  });

  factory AgySession.fromMap(Map<String, dynamic> m) => AgySession(
        id: m['id']?.toString() ?? '',
        title: m['title']?.toString() ?? '未命名',
        cwd: m['cwd']?.toString() ?? '',
        updatedAt: m['updatedAt'] is num
            ? DateTime.fromMillisecondsSinceEpoch((m['updatedAt'] as num).toInt())
            : null,
      );

  final String id;
  final String title;
  final String cwd;
  final DateTime? updatedAt;
}

/// ACP SessionModeState 投影（会话执行模式）。
class AgyModeState {
  const AgyModeState({required this.currentModeId, required this.availableModes});

  final String currentModeId;
  final List<AgyModeOption> availableModes;
}

class AgyModeOption {
  const AgyModeOption({required this.id, required this.name, this.description});

  final String id;
  final String name;
  final String? description;
}

/// ACP SessionConfigOption 投影（category = mode | model | model_config |
/// thought_level | …；select 型给 options，boolean 型给 currentValue 布尔）。
class AgyConfigOption {
  const AgyConfigOption({
    required this.id,
    required this.name,
    this.category = '',
    required this.currentValue,
    required this.options,
    this.isBoolean = false,
  });

  factory AgyConfigOption.fromMap(Map<String, dynamic> m) {
    final isBool = m['currentValue'] is bool;
    return AgyConfigOption(
      id: m['id']?.toString() ?? '',
      name: m['name']?.toString() ?? m['id']?.toString() ?? '',
      category: m['category']?.toString() ?? '',
      currentValue: m['currentValue'],
      isBoolean: isBool,
      options: [
        for (final raw in (m['options'] as List? ?? const []))
          // 选项可能是扁平列表或分组（groups）——只投影扁平项，分组打平。
          if (raw is Map)
            if (!(raw.containsKey('options') && raw['options'] is List))
              AgyConfigChoice(
                value: raw['value']?.toString() ?? '',
                name: raw['name']?.toString() ?? raw['value']?.toString() ?? '',
                description: raw['description']?.toString(),
              )
            else
              ...[
                for (final inner in raw['options'] as List)
                  if (inner is Map)
                    AgyConfigChoice(
                      value: inner['value']?.toString() ?? '',
                      name: inner['name']?.toString() ?? inner['value']?.toString() ?? '',
                      description: inner['description']?.toString(),
                    ),
              ],
      ],
    );
  }

  final String id;
  final String name;
  final String category;
  final Object? currentValue;

  /// select 型的可选值；boolean 型为空。
  final List<AgyConfigChoice> options;
  final bool isBoolean;

  bool get isSelect => !isBoolean && options.isNotEmpty;

  String get categoryLabel => switch (category) {
        'model' => '模型',
        'model_config' => '模型配置',
        'thought_level' => '思考强度',
        'mode' => '模式',
        '' => '其他',
        final s => s,
      };
}

class AgyConfigChoice {
  const AgyConfigChoice({required this.value, required this.name, this.description});

  final String value;
  final String name;
  final String? description;
}

/// 审批。
class AgyApproval {
  const AgyApproval({
    required this.id,
    required this.title,
    required this.body,
    required this.options,
  });

  final String id;
  final String title;
  final String body;
  final List<AgyOption> options;
}

class AgyOption {
  const AgyOption({required this.id, required this.label});
  final String id;
  final String label;
}

/// 待发送附件（发送时整帧 base64——8MB 上限见 [AgyConnectorClient.maxAttachmentBytes]）。
class AgyPendingAttachment {
  const AgyPendingAttachment({required this.name, required this.mime, required this.bytes});

  final String name;
  final String mime;
  final Uint8List bytes;
}
