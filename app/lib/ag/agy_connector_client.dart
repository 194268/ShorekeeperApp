import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// Antigravity 连接器客户端（复测 #11）。
///
/// 协议与边界见 docs/phase0/14-antigravity-remote-research.md §6：
/// - PC 侧必须有一个薄连接器（封装 `agy acp` ACP/stdio）——这是唯一硬边界，
///   App 无法在 PC 上启动进程；
/// - App ↔ 连接器 = Tailscale/LAN 上的 WebSocket + 首帧 token 鉴权；
/// - 会话持久化由 Antigravity 原生提供（session/load 重放），无需 tmux。
///
/// 本客户端是纯 UI 态机器：connect → auth_ok → sessions/turn/approval。
/// PC 侧连接器实现：[tooling/agy_connector.js]（复测 #15 项 6）。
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

  /// 会话列表（连接器 list 投影）。
  List<AgySession> sessions = const [];

  /// 进行中的回复流（sessionId → 已累计文本）。
  final Map<String, StringBuffer> _live = {};
  Map<String, String> get liveTexts =>
      {for (final e in _live.entries) e.key: e.value.toString()};

  /// 待审批。
  final List<AgyApproval> approvals = [];

  /// 额度（连接器可选上报）。
  ({int fiveHourPct, int weekPct})? usage;

  bool get connected => state == ConnectorState.ready;

  /// 连接（8s 硬超时；网络探针纪律）。
  ///
  /// [secret] = 连接器 `--secret` 启用的 AES-256-GCM 口令（可选）。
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
          _error = '连接已断开';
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
    }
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

  /// 刷新会话列表。
  void refreshSessions() => _send({'type': 'list'});

  /// 打开会话（session/load 重放）。
  /// 当前打开的会话（prompt 输入行的目标；复测 #15 项 5/6）。
  String? activeSessionId;

  void openSession(String sessionId) {
    activeSessionId = sessionId;
    _send({'type': 'open', 'sessionId': sessionId});
  }

  /// 发言。
  void sendPrompt(String sessionId, String text) =>
      _send({'type': 'prompt', 'sessionId': sessionId, 'text': text});

  /// 打断。
  void interrupt(String sessionId) =>
      _send({'type': 'interrupt', 'sessionId': sessionId});

  /// 审批应答。
  void answerApproval(String id, String optionId) =>
      _send({'type': 'approval_answer', 'id': id, 'optionId': optionId});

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
        state = ConnectorState.idle;
        _error = 'token 被拒绝';
      case 'sessions':
        sessions = [
          if (frame['items'] is List)
            for (final s in frame['items'] as List)
              if (s is Map) AgySession.fromMap(Map<String, dynamic>.from(s)),
        ];
      case 'turn':
        final sid = frame['sessionId']?.toString() ?? '';
        final buf = _live.putIfAbsent(sid, StringBuffer.new);
        buf.write(frame['text']?.toString() ?? '');
      case 'turn_end':
        _live.remove(frame['sessionId']?.toString());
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

enum ConnectorState { idle, connecting, ready }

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
