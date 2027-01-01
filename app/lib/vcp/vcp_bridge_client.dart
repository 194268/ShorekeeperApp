import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// VCP 黑海岸桥（ShorekeeperWeb）客户端 —— legacy WebView 壳所消费的同一座桥。
///
/// 端点（server.js v0.3.8）：
/// GET  /api/state   → {ok, model, topic, count, busy}
/// GET  /api/topics  → {ok, topics:[{id,name,...}], current:{id,name}}
/// GET  /api/events  → SSE（chat-end / history / topic-activity / online / offline）
/// GET  /api/usage   → {ok, cached, level, windows:[{scope,percentage,nextResetTime}], monthly:{used,limit}, fetchedAt}
///                    错误：{ok:false, error:TOKEN_EXPIRED|TOKEN_MISSING|UPSTREAM_ERROR, message}
/// POST /api/send    {text, attachments?} / POST /api/interrupt / POST /api/regenerate
/// POST /api/edit    {messageId, newText, regen}
/// POST /api/delete  {messageId}   （v0.3.8：assistant 删该条 / user 删该条及其后）
/// POST /api/upload  {name, mime, dataB64} → {ok, url:file://…, attachment:{type,src,name,size}}
///                   （v0.3.9：附件落盘 uploads/；#18 项 8）
/// POST /api/topics/create {name} / POST /api/topics/switch {topicId}
///
/// 鉴权：桥 skweb.config.json token 非空时需 `?token=` 或 `x-sk-token` 头
/// （authOK 同款）；当前部署 token 为空 = 免鉴权，字段保留以兼容收紧。
class VcpBridgeClient {
  VcpBridgeClient({required this.baseUrlProvider, this.tokenProvider});

  /// 桥 base URL（默认与守听服务同源：DSH 主机 :7777，可被设置页覆盖）。
  final String? Function() baseUrlProvider;
  final String? Function()? tokenProvider;

  static const _connectTimeout = Duration(seconds: 6);
  static const _readTimeout = Duration(seconds: 15);

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrlProvider() ?? '';
    final u = Uri.parse(base);
    final q = <String, String>{...?query};
    final t = tokenProvider?.call();
    if (t != null && t.isNotEmpty) q['token'] = t;
    return Uri(
      scheme: u.scheme.isEmpty ? 'http' : u.scheme,
      host: u.host,
      port: u.port == 0 ? 7777 : u.port,
      path: path,
      queryParameters: q.isEmpty ? null : q,
    );
  }

  Map<String, String> get _headers => {
        'accept': 'application/json',
        if (tokenProvider?.call() case final String t when t.isNotEmpty)
          'x-sk-token': t,
      };

  Future<Map<String, dynamic>> _getJson(String path,
      [Map<String, String>? query]) async {
    final client = HttpClient();
    client.connectionTimeout = _connectTimeout;
    try {
      final req =
          await client.getUrl(_uri(path, query)).timeout(_connectTimeout);
      for (final e in _headers.entries) {
        req.headers.set(e.key, e.value);
      }
      final res = await req.close().timeout(_readTimeout);
      final body = await res.transform(utf8.decoder).join().timeout(_readTimeout);
      if (res.statusCode != 200) {
        throw VcpBridgeException('HTTP ${res.statusCode}', body);
      }
      final j = jsonDecode(body);
      return j is Map<String, dynamic> ? j : throw VcpBridgeException('非 JSON 响应', body);
    } on SocketException catch (e) {
      throw VcpBridgeException('桥不可达：${e.message}');
    } on TimeoutException {
      throw VcpBridgeException('桥请求超时');
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _postJson(String path, Object? body) async {
    final client = HttpClient();
    client.connectionTimeout = _connectTimeout;
    try {
      final req =
          await client.postUrl(_uri(path)).timeout(_connectTimeout);
      for (final e in _headers.entries) {
        req.headers.set(e.key, e.value);
      }
      req.headers.set('content-type', 'application/json');
      req.add(utf8.encode(jsonEncode(body ?? {})));
      final res = await req.close().timeout(_readTimeout);
      final text = await res.transform(utf8.decoder).join().timeout(_readTimeout);
      final j = jsonDecode(text);
      if (j is! Map<String, dynamic>) {
        throw VcpBridgeException('非 JSON 响应', text);
      }
      if (res.statusCode != 200 || j['ok'] != true) {
        throw VcpBridgeException(
            j['error']?.toString() ?? 'HTTP ${res.statusCode}', text);
      }
      return j;
    } on SocketException catch (e) {
      throw VcpBridgeException('桥不可达：${e.message}');
    } on TimeoutException {
      throw VcpBridgeException('桥请求超时');
    } finally {
      client.close(force: true);
    }
  }

  // ---- 状态与话题 ----

  Future<VcpState> fetchState() async {
    final j = await _getJson('/api/state');
    final topic = j['topic'];
    return VcpState(
      model: j['model']?.toString() ?? '',
      // 实测形状：topic 是对象 {id, name}（v0.3.2 起话题持久化）
      topicId: topic is Map<String, dynamic>
          ? topic['id']?.toString() ?? ''
          : topic?.toString() ?? '',
      messageCount: (j['count'] as num?)?.toInt() ?? 0,
      busy: j['busy'] == true,
    );
  }

  Future<VcpTopics> fetchTopics() async {
    final j = await _getJson('/api/topics');
    final list = j['topics'];
    return VcpTopics(
      topics: [
        if (list is List)
          for (final t in list)
            if (t is Map<String, dynamic>)
              VcpTopic(
                id: t['id']?.toString() ?? '',
                name: t['name']?.toString() ?? '',
              ),
      ],
      currentId: (j['current'] as Map<String, dynamic>?)?['id']?.toString() ?? '',
    );
  }

  Future<void> createTopic(String name) =>
      _postJson('/api/topics/create', {'name': name});

  Future<void> switchTopic(String topicId) =>
      _postJson('/api/topics/switch', {'topicId': topicId});

  // ---- 对话动作 ----

  Future<void> send(String text, {List<Map<String, dynamic>>? attachments}) =>
      _postJson('/api/send', {
        'text': text,
        // #18 项 8：已上传附件的引用（/api/upload 返回的 url/name/mime/size）
        if (attachments != null && attachments.isNotEmpty) 'attachments': attachments,
      });

  /// #18 项 8：附件上传（桥 v0.3.9）——base64 → 桥 uploads/ 落盘 →
  /// 返回 {url, name, mime, size, attachment:{type,src,name,size}}（VCPChat
  /// 同款形状；桌面端打开同一话题可见）。
  Future<Map<String, dynamic>> uploadAttachment(
      String name, String mime, Uint8List bytes) async {
    final j = await _postJson('/api/upload', {
      'name': name,
      'mime': mime,
      'dataB64': base64Encode(bytes),
    });
    if (j['ok'] != true) {
      throw VcpBridgeException((j['error'] ?? '上传失败').toString());
    }
    return j;
  }

  Future<void> interrupt() => _postJson('/api/interrupt', {});

  Future<void> regenerate() => _postJson('/api/regenerate', {});

  Future<void> editMessage(String messageId, String newText,
          {bool regen = true}) =>
      _postJson('/api/edit', {'messageId': messageId, 'newText': newText, 'regen': regen});

  /// 删除回复（桥 v0.3.8 /api/delete）：assistant 只删该条；user 删该条及其后。
  Future<void> deleteMessage(String messageId) =>
      _postJson('/api/delete', {'messageId': messageId});

  // ---- GLM 油表 ----

  Future<GlmUsage?> fetchUsage({bool force = false}) async {
    final j = await _getJson('/api/usage', {if (force) 'refresh': '1'});
    if (j['ok'] != true) {
      throw VcpBridgeException(
          '${j['error'] ?? 'UPSTREAM_ERROR'}: ${j['message'] ?? ''}');
    }
    return GlmUsage.fromJson(j);
  }

  // ---- SSE 守听（Flutter 侧直连；后台常驻由原生 GuardService 负责） ----

  /// 连接 /api/events，解析 SSE 帧为 [VcpSseEvent] 流。
  /// 断线由调用方决定重连（后台场景已由 GuardService 覆盖，此流面向前台页）。
  Stream<VcpSseEvent> connectEvents() async* {
    final client = HttpClient();
    client.connectionTimeout = _connectTimeout;
    try {
      final req = await client
          .getUrl(_uri('/api/events'))
          .timeout(_connectTimeout);
      for (final e in _headers.entries) {
        req.headers.set(e.key, e.value);
      }
      req.headers.set('accept', 'text/event-stream');
      final res = await req.close().timeout(_connectTimeout);
      if (res.statusCode != 200) {
        throw VcpBridgeException('SSE HTTP ${res.statusCode}');
      }
      String? event;
      final data = StringBuffer();
      await for (final line in res
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (line.isEmpty) {
          if (event != null && data.isNotEmpty) {
            yield VcpSseEvent(event, data.toString());
          }
          event = null;
          data.clear();
        } else if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          data.write(line.substring(5).trim());
        } else if (line.startsWith('retry:')) {
          continue;
        }
      }
    } finally {
      client.close(force: true);
    }
  }
}

class VcpSseEvent {
  const VcpSseEvent(this.event, this.data);
  final String event;
  final String data;

  Map<String, dynamic>? get json {
    try {
      final j = jsonDecode(data);
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }
}

class VcpBridgeException implements Exception {
  VcpBridgeException(this.message, [this.body]);
  final String message;
  final String? body;
  @override
  String toString() => message;
}

class VcpState {
  const VcpState({
    required this.model,
    required this.topicId,
    required this.messageCount,
    required this.busy,
  });
  final String model;
  final String topicId;
  final int messageCount;
  final bool busy;
}

class VcpTopic {
  const VcpTopic({required this.id, required this.name});
  final String id;
  final String name;
}

class VcpTopics {
  const VcpTopics({required this.topics, required this.currentId});
  final List<VcpTopic> topics;
  final String currentId;
}

/// 桥历史消息（history.json 行形状：{id, role, name?, content, attachments?, timestamp}）。
class VcpMessage {
  const VcpMessage({
    required this.id,
    required this.role,
    required this.content,
    this.name,
    this.attachments = const [],
    this.timestamp,
  });

  factory VcpMessage.fromJson(Map<String, dynamic> j) => VcpMessage(
        id: j['id']?.toString() ?? '',
        role: j['role']?.toString() ?? '',
        content: j['content']?.toString() ?? '',
        name: j['name']?.toString(),
        // 复测 #5：图片附件（{type, src: file://…, name, size}）
        attachments: [
          if (j['attachments'] is List)
            for (final a in j['attachments'] as List)
              if (a is Map<String, dynamic>)
                VcpAttachment(
                  type: a['type']?.toString() ?? '',
                  src: a['src']?.toString() ?? '',
                  name: a['name']?.toString() ?? '',
                ),
        ],
        timestamp: j['timestamp'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                (j['timestamp'] as num).toInt())
            : null,
      );

  final String id;
  final String role;
  final String content;
  final String? name;
  final List<VcpAttachment> attachments;
  final DateTime? timestamp;
  bool get isUser => role == 'user';
  bool get isAssistant => role == 'assistant';
}

/// 消息附件（复测 #5：图片显示）。
class VcpAttachment {
  const VcpAttachment({
    required this.type,
    required this.src,
    required this.name,
  });

  final String type;
  final String src;
  final String name;

  bool get isImage => type.startsWith('image/') || _imgExt.hasMatch(name);

  static final _imgExt =
      RegExp(r'\.(png|jpe?g|gif|webp|bmp)$', caseSensitive: false);
}

/// GLM Coding Plan 用量油表（桥 /api/usage 投影；token 留在 PC 侧不落地手机）。
class GlmUsage {
  const GlmUsage({
    required this.level,
    required this.windows,
    required this.monthly,
    required this.fetchedAt,
  });

  factory GlmUsage.fromJson(Map<String, dynamic> j) => GlmUsage(
        level: j['level']?.toString() ?? '',
        windows: [
          if (j['windows'] is List)
            for (final w in j['windows'] as List)
              if (w is Map<String, dynamic>)
                GlmWindow(
                  scope: w['scope']?.toString() ?? '',
                  percentage:
                      (w['percentage'] as num?)?.toDouble().clamp(0, 100) ?? 0,
                  nextResetTime:
                      DateTime.fromMillisecondsSinceEpoch(
                          ((w['nextResetTime'] as num?) ?? 0).toInt()),
                ),
        ],
        monthly: j['monthly'] is Map<String, dynamic>
            ? (used: ((j['monthly'] as Map<String, dynamic>)['used'] as num?)?.toInt() ?? 0,
                limit: ((j['monthly'] as Map<String, dynamic>)['limit'] as num?)?.toInt() ?? 0)
            : null,
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(
            ((j['fetchedAt'] as num?) ?? 0).toInt()),
      );

  final String level;
  final List<GlmWindow> windows;
  final ({int used, int limit})? monthly;
  final DateTime fetchedAt;
}

class GlmWindow {
  const GlmWindow({
    required this.scope,
    required this.percentage,
    required this.nextResetTime,
  });
  final String scope; // '5h' | 'week'
  final double percentage;
  final DateTime nextResetTime;
  String get label => switch (scope) {
        '5h' => '5 小时窗',
        'week' => '本周',
        _ => scope,
      };
}

/// 油表调试视图（列表页快速接入用）。
@visibleForTesting
String describeGlmUsage(GlmUsage u) => u.windows
    .map((w) => '${w.label} ${w.percentage.toStringAsFixed(0)}%')
    .join(' · ');
