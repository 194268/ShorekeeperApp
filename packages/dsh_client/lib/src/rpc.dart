/// Unary RPC 载体 —— POST /api/<endpoint>，信封 client-request/server-response。
///
/// 协议铁律（源码级验证）：
/// - 业务失败与网关失败都是 HTTP 200，靠 result.ok 区分；
/// - 响应 rpcId 必须原样回显，不匹配即协议错误；
/// - session/list 的参数键是 `_request`（带下划线），其余端点一律 `request`。
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

class DshRpcException implements Exception {
  DshRpcException(this.message, {this.code, this.details});
  final String message;
  final String? code;
  final Object? details;
  @override
  String toString() => 'DshRpcException(${code ?? '—'}): $message';
}

class DshRpcResult {
  DshRpcResult({required this.ok, this.value, this.error, this.code, this.message});
  final bool ok;
  final Object? value;
  final Object? error;

  /// 业务错误码与可读消息（ok=false 时）。
  final String? code;
  final String? message;
}

class DshRpc {
  DshRpc({required this.baseUrl, http.Client? client})
      : _ownedClient = client == null,
        _client = client ?? http.Client();

  final Uri baseUrl;
  final http.Client _client;
  final bool _ownedClient;
  final Uuid _uuid = const Uuid();

  /// 会话 cookie（dsh-auth-*=v1.…）。
  String? cookieHeader;

  static const _connectTimeout = Duration(seconds: 10);

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        'accept': 'application/json',
        if (cookieHeader != null) 'cookie': cookieHeader!,
      };

  /// [args] 为 payload.args 原样内容（键名由调用方决定：_request/request）。
  Future<DshRpcResult> call(String endpoint, Map<String, Object?> args) async {
    final rpcId = _uuid.v4();
    final body = jsonEncode({
      'type': 'client-request',
      'rpcId': rpcId,
      'method': endpoint,
      'payload': {'args': args},
    });
    final uri = baseUrl.resolve('/api/$endpoint');
    try {
      final resp = await _client
          .post(uri, headers: _headers, body: body)
          .timeout(_connectTimeout);
      if (resp.statusCode == 401) {
        throw DshRpcException('unauthorized — cookie stale', code: 'unauthorized');
      }
      if (resp.statusCode == 403) {
        throw DshRpcException('forbidden — fence rejected', code: 'forbidden');
      }
      if (resp.statusCode != 200) {
        throw DshRpcException('transport failure HTTP ${resp.statusCode}',
            code: 'transport');
      }
      final raw = utf8.decode(resp.bodyBytes);
      return _parse(raw, rpcId, endpoint);
    } on TimeoutException {
      throw DshRpcException('timeout for $endpoint', code: 'timeout');
    } on FormatException catch (e) {
      throw DshRpcException('bad JSON for $endpoint: $e', code: 'transport');
    } on http.ClientException catch (e) {
      throw DshRpcException('network failure for $endpoint: ${e.message}',
          code: 'network');
    }
  }

  /// 原始字节 POST（file-upload 二进制路由 `POST /api/session/uploadFileBinary`
  /// 专用；engine `client.js` 同款 octet-stream + cookie）。返回
  /// `(statusCode, 解码后的 JSON body 或 null)`。默认超时 10 分钟
  /// （引擎对该路由放宽的传输超时）。
  Future<(int, Map<String, dynamic>?)> postRaw(
    String path,
    List<int> bytes, {
    Duration timeout = const Duration(minutes: 10),
  }) async {
    final uri = baseUrl.resolve(path);
    final req = http.Request('POST', uri)
      ..headers['content-type'] = 'application/octet-stream'
      ..bodyBytes = bytes;
    if (cookieHeader != null) req.headers['cookie'] = cookieHeader!;
    try {
      final resp = await _client.send(req).timeout(timeout);
      final bodyBytes = await resp.stream.toBytes().timeout(timeout);
      final text = utf8.decode(bodyBytes, allowMalformed: true);
      Object? decoded;
      if (text.isNotEmpty) {
        try {
          decoded = jsonDecode(text);
        } on FormatException {
          decoded = null;
        }
      }
      return (resp.statusCode, decoded is Map<String, dynamic> ? decoded : null);
    } on TimeoutException {
      throw DshRpcException('timeout for binary upload', code: 'timeout');
    } on FormatException catch (e) {
      throw DshRpcException('bad JSON for binary upload: $e', code: 'transport');
    } on http.ClientException catch (e) {
      throw DshRpcException('network failure for binary upload: ${e.message}',
          code: 'network');
    }
  }

  DshRpcResult _parse(String raw, String rpcId, String endpoint) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw DshRpcException('non-object response for $endpoint', code: 'transport');
    }
    final returnedId = decoded['rpcId'];
    final result = decoded['result'];
    if (result is! Map<String, dynamic>) {
      // 网关校验失败可能回显 invalid-request 替代 rpcId —— 按缺 result 判定传输层错。
      throw DshRpcException(
        'no result envelope for $endpoint (rpcId got $returnedId)',
        code: 'transport',
      );
    }
    if (returnedId is String && returnedId != rpcId) {
      throw DshRpcException(
        'rpcId mismatch for $endpoint: sent $rpcId, got $returnedId',
        code: 'transport',
      );
    }
    if (result['ok'] == true) {
      return DshRpcResult(ok: true, value: result['value']);
    }
    final err = result['error'];
    final errMap = err is Map<String, dynamic> ? err : null;
    return DshRpcResult(
      ok: false,
      error: err,
      code: errMap?['code']?.toString(),
      message: errMap?['message']?.toString() ?? err?.toString() ?? 'unknown error',
    );
  }

  void close() {
    if (_ownedClient) _client.close();
  }
}
