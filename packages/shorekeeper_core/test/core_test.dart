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
}
