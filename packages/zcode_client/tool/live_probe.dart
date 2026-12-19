// 活体验证探针（无 JWT 可验证的部分；带硬超时，总预算 ~40s）
// 用法: dart run tool/live_probe.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  // ① token 端点：无 JWT → 401（既有实测复现）
  await _step('① POST /api/v1/remote/token（无 JWT）', () async {
    final c = HttpClient();
    c.connectionTimeout = const Duration(seconds: 8);
    final req = await c
        .postUrl(Uri.parse('https://zcode.z.ai/api/v1/remote/token'))
        .timeout(const Duration(seconds: 8));
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode('{"role":"terminal"}'));
    final res = await req.close().timeout(const Duration(seconds: 8));
    final body = await res.transform(utf8.decoder).join();
    print('  status=${res.statusCode} body=${body.substring(0, body.length.clamp(0, 160))}');
    c.close(force: true);
    return res.statusCode == 401;
  });

  // ② relay WS：无效 token → 服务端拒接方式（close code/reason）
  await _step('② WS /api/v1/remote/ws2?token=INVALID', () async {
    try {
      final ws = await WebSocket.connect(
        'wss://zcode.z.ai/api/v1/remote/ws2?token=INVALID_PROBE_0123456789',
      ).timeout(const Duration(seconds: 10));
      // 连上了：发 auth_init 看响应
      ws.add(jsonEncode({
        'type': 'auth_init',
        'device_sid': 'd_RcqmUaWfrLenv7AvXGg5yP',
        'client_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      }));
      final first = await ws.first.timeout(const Duration(seconds: 8));
      print('  首帧: $first');
      await ws.close();
      return true;
    } on WebSocketException catch (e) {
      print('  WS 拒接: $e');
      return true; // 拒接本身也是有效观测
    } on TimeoutException {
      print('  超时（10s）');
      return true;
    }
  });

  // ③ OAuth token 端点假 code → 业务错误码（当日已实测 3016，此处复证连通）
  await _step('③ POST /api/v1/oauth/token（假 code）', () async {
    final c = HttpClient();
    c.connectionTimeout = const Duration(seconds: 8);
    final req = await c
        .postUrl(Uri.parse('https://zcode.z.ai/api/v1/oauth/token'))
        .timeout(const Duration(seconds: 8));
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({
      'provider': 'zai',
      'code': 'probe-fake',
      'redirect_uri': 'https://zcode.z.ai/web-remote/callback',
      'state': 'probe',
    })));
    final res = await req.close().timeout(const Duration(seconds: 8));
    final body = await res.transform(utf8.decoder).join();
    final j = jsonDecode(body);
    print('  code=${j['code']} msg=${j['msg']}');
    c.close(force: true);
    return j['code'] == 3016;
  });
}

Future<void> _step(String name, Future<bool> Function() body) async {
  final sw = Stopwatch()..start();
  var ok = false;
  try {
    ok = await body();
  } catch (e) {
    print('  异常: $e');
  }
  print('${ok ? "✓" : "✗"} $name (${sw.elapsedMilliseconds}ms)');
}
