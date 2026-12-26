import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

void main() {
  group('AgentTurn', () {
    test('prompt/response 投影', () {
      final user = AgentTurn(role: 'user', text: '你好');
      final bot = AgentTurn(role: 'assistant', text: '你好！有什么可以帮你？');
      expect(user.prompt, '你好');
      expect(user.response, isEmpty);
      expect(bot.prompt, isEmpty);
      expect(bot.response, contains('帮你'));
    });
  });

  group('CredentialVault', () {
    test('InMemoryVault 命名空间隔离与擦除', () async {
      final v = InMemoryVault();
      await v.writeSecret('dsh/a', 'cookie', 'c1');
      await v.writeSecret('zcode/b', 'pairUrl', 'u1');
      expect(await v.readSecret('dsh/a', 'cookie'), 'c1');
      expect((await v.namespaces()).length, 2);
      await v.deleteNamespace('dsh/a');
      expect(await v.readSecret('dsh/a', 'cookie'), isNull);
      expect((await v.namespaces()).length, 1);
      await v.wipeAll();
      expect(await v.namespaces(), isEmpty);
    });
  });

  group('PairedDevice', () {
    test('copyWith 保留未改字段', () {
      final d = PairedDevice(
        id: 'dev1',
        platform: AgentPlatform.zcode,
        label: '书桌台机',
        addedAt: DateTime(2026, 12, 18),
      );
      final d2 = d.copyWith(label: '客厅工作站', credentialInvalid: true);
      expect(d2.label, '客厅工作站');
      expect(d2.id, 'dev1');
      expect(d2.credentialInvalid, isTrue);
    });
  });

  group('AdapterStatus', () {
    test('复测 #12：clearDetail+detail 同传时 detail 必须胜出', () {
      const s = AdapterStatus(
          auth: AuthState.authenticating, link: LinkState.connecting);
      // 旧实现把精确错误文案（配对被占用 / 桌面未响应引导）清成 null
      final s2 = s.copyWith(
          link: LinkState.disconnected,
          clearDetail: true,
          detail: '配对被其他终端占用');
      expect(s2.detail, '配对被其他终端占用');
      // 只传 clearDetail → 清空
      final s3 = s2.copyWith(clearDetail: true);
      expect(s3.detail, isNull);
      // 不传 detail/clearDetail → 保留
      final s4 = s2.copyWith(link: LinkState.connected);
      expect(s4.detail, '配对被其他终端占用');
    });
  });
}
