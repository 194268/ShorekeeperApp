import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/adapters/antigravity_adapter.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

// 注：flutter_test 对 HttpClient 有全局 Mock（_MockHttpOverrides，binding.dart
// setupHttpOverrides），loopback 全链路 HTTP 无法在 widget test 内完成。
// 因此响应分类走纯函数 [classifyAgResponse] 直测；socket 层仅保留
// 「连接拒绝 → unreachable」路径（发生在 Mock 生效前的 OS 层，可复现）。

void main() {
  group('Antigravity 探针分类（纯函数）', () {
    test('200 → ready', () {
      final (s, d) = classifyAgResponse(200, '');
      expect(s, AgPageState.ready);
      expect(d, contains('可达'));
    });

    test('302 → accounts.google.com → needsAuth（重新授权提示）', () {
      final (s, d) = classifyAgResponse(
          302, 'https://accounts.google.com/SignIn?continue=antigravity');
      expect(s, AgPageState.needsAuth);
      expect(d, contains('重新授权'));
    });

    test('302 → 非登录页 → ready', () {
      final (s, d) = classifyAgResponse(302, 'https://antigravity.google.com/r/x');
      expect(s, AgPageState.ready);
    });

    test('401/403 → needsAuth', () {
      expect(classifyAgResponse(401, '').$1, AgPageState.needsAuth);
      expect(classifyAgResponse(403, '').$1, AgPageState.needsAuth);
    });

    test('500 → needsAuth（异常响应不外发 ready）', () {
      expect(classifyAgResponse(500, '').$1, AgPageState.needsAuth);
    });
  });

  group('Antigravity 探针状态机（socket 层）', () {
    late AntigravityAdapter adapter;

    setUp(() {
      adapter = AntigravityAdapter();
      return adapter.init(InMemoryVault(), ConsoleAdapterLog());
    });

    tearDown(() => adapter.dispose());

    test('未配对 → unpaired', () async {
      final o = await adapter.probeInstance(timeout: const Duration(seconds: 1));
      expect(o.state, AgPageState.unpaired);
    });

    test('连接拒绝 → unreachable（区别于过期）', () async {
      // 绑定后立刻关闭 → 端口拒连（OS 层 RST，Mock 不影响）
      final server = await HttpServer.bind('127.0.0.1', 0);
      final port = server.port;
      await server.close();
      final o = await adapter.probeInstance(
          url: Uri.parse('http://127.0.0.1:$port/r/abc'),
          timeout: const Duration(seconds: 3));
      expect(o.state, AgPageState.unreachable);
      expect(o.detail, contains('不可达'));
      expect(adapter.pageState, AgPageState.unreachable);
    });

    test('ready 分类应用到适配器状态 + 统一事件流', () async {
      final events = <AgentEvent>[];
      final sub = adapter.events.listen(events.add);
      addTearDown(sub.cancel);
      adapter.applyProbeForTest(
          classifyAgResponse(200, ''), 'http://antigravity.google.com/r/x');
      await Future<void>.delayed(Duration.zero); // 广播流异步投递
      expect(adapter.pageState, AgPageState.ready);
      expect(adapter.status.value.auth, AuthState.authenticated);
      expect(
          events.whereType<SessionStateEvent>().last.status, SessionStatus.running);
    });
  });

  group('Antigravity 凭据持久化（加密册）', () {
    test('loginFromUrl 写入 instance + completeExternalLogin 加密存 token', () async {
      final vault = InMemoryVault();
      final adapter = AntigravityAdapter();
      await adapter.init(vault, ConsoleAdapterLog());
      addTearDown(adapter.dispose);

      // 未接 launcher：登录落「待人工打开」状态但不失败
      final r = await adapter.loginFromUrl(
          Uri.parse('https://antigravity.google.com/r/instXyz123'));
      expect(r.ok, isTrue);
      expect(await vault.readSecret('ag/instXyz123', 'instanceUrl'),
          'https://antigravity.google.com/r/instXyz123');

      final r2 = await adapter.completeExternalLogin(
          {'instanceId': 'instXyz123', 'token': 'tok_secret'});
      expect(r2.ok, isTrue);
      expect(adapter.hasSessionToken, isTrue);
      // token 落密文册
      expect(await vault.readSecret('ag/instXyz123', 'sessionToken'), 'tok_secret');

      // 重启恢复：init 重读 → token 已恢复
      final adapter2 = AntigravityAdapter();
      await adapter2.init(vault, ConsoleAdapterLog());
      addTearDown(adapter2.dispose);
      expect(adapter2.hasSessionToken, isTrue);
      expect(adapter2.hasInstance, isTrue);
    });

    test('无效 URL 拒绝', () async {
      final adapter = AntigravityAdapter();
      await adapter.init(InMemoryVault(), ConsoleAdapterLog());
      addTearDown(adapter.dispose);
      final r = await adapter.loginFromUrl(Uri.parse('https://evil.com/r/abc'));
      expect(r.ok, isFalse);
    });

    test('forgetDevice 清空 token 与 instance', () async {
      final vault = InMemoryVault();
      final adapter = AntigravityAdapter();
      await adapter.init(vault, ConsoleAdapterLog());
      addTearDown(adapter.dispose);
      await adapter.loginFromUrl(
          Uri.parse('https://antigravity.google.com/r/instDel789'));
      await adapter.completeExternalLogin(
          {'instanceId': 'instDel789', 'token': 'tok'});
      await adapter.forgetDevice('instDel789');
      expect(await vault.readSecret('ag/instDel789', 'sessionToken'), isNull);
      expect(adapter.hasInstance, isFalse);
      expect(adapter.hasSessionToken, isFalse);
    });
  });
}
