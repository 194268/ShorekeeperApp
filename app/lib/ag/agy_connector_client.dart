import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Antigravity 连接器客户端（复测 #11 引入；复测 #16 重写为完整会话层）。
///
/// 协议与边界见 docs/phase0/14-antigravity-remote-research.md §6：
/// - PC 侧必须有一个薄连接器（封装 `agy acp` ACP/stdio）——这是唯一硬边界，
///   App 无法在 PC 上启动进程；
/// - App ↔ 连接器 = Tailscale/LAN 上的 WebSocket + 首帧 token 鉴权；
/// - 会话持久化由 Antigravity 原生提供（session/load 重放），无需 tmux。
///
/// 复测 #16：
/// - **token 生命周期**：PC 端连接器每次启动都重新生成 token（除非 --token），
///   PC 重启后旧 token 必失效。鉴权被拒 → [ConnectorState.needsAuth] 并
///   **清除已存 token**，UI 提示重新输入——不再静默失败。
/// - **配置持久化**：URL（shared_preferences）+ token/secret（加密 vault，
///   命名空间 `agy.connector`）。token 被拒即擦除；secret 保留（不随 PC 重启变）。
/// - **会话转录模型**：turn 帧按 (sessionId → `List<AgyTurn>`) 累积（user/text/
///   thinking/step/system），`turn_end`/`history_end` 收束流式标记——
///   「点开历史会话看到内容」= session/load 重放的 user/text 块进转录。
/// - **新会话**：`new` 帧 → `session_new` 回帧。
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

  // —— 持久化（复测 #16）：URL = prefs 明文；token/secret = 注入的加密存储
  //    （App 侧接 CredentialVault，命名空间由 Shell 决定）——
  static const _prefsUrlKey = 'agy.connector.url';

  /// 持久化读出的配置（UI 预填）。token 失效被拒后自动清空。
  String savedUrl = '';
  String savedToken = '';
  String savedSecret = '';

  /// 注入的加密存储（AG Shell initState 时接线；空则跳过持久化——测试环境）。
  Future<String?> Function(String key)? secretReader;
  Future<void> Function(String key, String value)? secretWriter;
  Future<void> Function(String key)? secretDeleter;

  /// 会话列表（连接器 list 投影）。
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

  /// 该会话是否正在流式回复（有 streaming turn）。
  bool isStreaming(String sessionId) =>
      transcriptOf(sessionId).any((t) => t.streaming);

  /// 待审批。
  final List<AgyApproval> approvals = [];

  /// 额度（连接器可选上报）。
  ({int fiveHourPct, int weekPct})? usage;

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

  /// PC 端重启后旧 token 失效——擦除存储的 token，回到「重新输入」态。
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

  /// 打开会话（session/load 历史重放 → turn 帧 + history_end）。
  void openSession(String sessionId) {
    activeSessionId = sessionId;
    _transcripts.putIfAbsent(sessionId, () => []);
    _loadingHistory.add(sessionId);
    _send({'type': 'open', 'sessionId': sessionId});
    notifyListeners();
  }

  /// 新会话（复测 #16）：`new` 帧 → `session_new` 回帧。
  void newSession() => _send({'type': 'new'});

  /// 发言。
  void sendPrompt(String sessionId, String text) =>
      _send({'type': 'prompt', 'sessionId': sessionId, 'text': text});

  /// 打断。
  void interrupt(String sessionId) =>
      _send({'type': 'interrupt', 'sessionId': sessionId});

  /// 审批应答。
  void answerApproval(String id, String optionId) =>
      _send({'type': 'approval_answer', 'id': id, 'optionId': optionId});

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
        // 复测 #16：PC 重启后旧 token 失效 → 显式「重新输入」态 + 擦除存储
        state = ConnectorState.needsAuth;
        _error = 'token 已失效（PC 端连接器重启后旧 token 不再有效）——'
            '请在 PC 控制台取新 token 重新输入';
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
        _appendTurn(
            sid, frame['kind']?.toString() ?? 'text', frame['text']?.toString() ?? '');
      case 'turn_end':
        final sid = frame['sessionId']?.toString() ?? '';
        _endTurns(sid);
      case 'history_end':
        final sid = frame['sessionId']?.toString() ?? '';
        _endTurns(sid);
        _loadingHistory.remove(sid);
      case 'error':
        final code = frame['code']?.toString() ?? '';
        final msg = frame['message']?.toString() ?? '';
        _error = '连接器错误（$code）：$msg';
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
    }
    notifyListeners();
  }

  @override
  void dispose() {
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

class AgySession {
  AgySession.fromMap(Map<String, dynamic> m)
      : id = m['id']?.toString() ?? '',
        title = m['title']?.toString() ?? '未命名',
        updatedAt = m['updatedAt'] is num
            ? DateTime.fromMillisecondsSinceEpoch((m['updatedAt'] as num).toInt())
            : null;

  final String id;
  final String title;
  final DateTime? updatedAt;
}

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
