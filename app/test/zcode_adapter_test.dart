// ZcodeAdapter 登录/凭据/事件投影测试（V2 URL 与真实形态同构，值全部合成）
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:shorekeeper_app/adapters/zcode_adapter.dart';

class _MemVault implements CredentialVault {
  final _m = <String, Map<String, String>>{};
  @override
  Future<bool> get available async => true;
  @override
  Future<void> writeSecret(String n, String k, String v) async =>
      _m.putIfAbsent(n, () => {})[k] = v;
  @override
  Future<String?> readSecret(String n, String k) async => _m[n]?[k];
  @override
  Future<void> deleteSecret(String n, String k) async => _m[n]?.remove(k);
  @override
  Future<void> deleteNamespace(String n) async => _m.remove(n);
  @override
  Future<void> wipeAll() async => _m.clear();
  @override
  Future<List<String>> namespaces() async => _m.keys.toList();
}

void main() {
  test('登录：非法 URL 拒绝', () async {
    final a = ZcodeAdapter();
    await a.init(_MemVault(), ConsoleAdapterLog());
    final r = await a.loginFromUrl(Uri.parse('https://example.com/?x=1'));
    expect(r.ok, isFalse);
    expect(r.error, contains('不是有效'));
    await a.dispose();
  });

  test('登录：V2 形态解析通过并落保险库（无 relay JWT → authRequired 提示）', () async {
    final vault = _MemVault();
    final a = ZcodeAdapter();
    await a.init(vault, ConsoleAdapterLog());
    final r = await a.loginFromUrl(Uri.parse(
        'https://zcode.z.ai/remote/v4?app_version=4.2.1&sid=SYNTHSID&mid=SYNTHMID&name=PC1'));
    // 无 JWT 注入 → connect 抛 RelayAuthRequired → loginFromUrl 返回明确错误
    expect(r.ok, isFalse);
    expect(r.error, contains('z.ai JWT'));
    // 但设备凭据应已落库（密文册），设备元数据可列出
    final devices = await a.listDevices();
    expect(devices, isNotEmpty);
    expect(devices.first.label, 'PC1');
    final ns = (await vault.namespaces()).first;
    expect(await vault.readSecret(ns, 'sid'), 'SYNTHSID');
    expect(await vault.readSecret(ns, 'mid'), 'SYNTHMID');
    await a.dispose();
  });

  test('登出：wipeCredentials 删除本平台密文', () async {
    final vault = _MemVault();
    final a = ZcodeAdapter();
    await a.init(vault, ConsoleAdapterLog());
    await a.loginFromUrl(Uri.parse(
        'https://zcode.z.ai/remote/v4?app_version=4.2.1&sid=S2&mid=M2&name=PC2'));
    expect((await vault.namespaces()), isNotEmpty);
    await a.logout(wipeCredentials: true);
    expect((await vault.namespaces()), isEmpty);
    expect((await a.listDevices()), isEmpty);
    await a.dispose();
  });

  test('复测 #15 项 4：额度查询错误透传（桥未就绪 → 精确错误而非笼统 null）', () async {
    final a = ZcodeAdapter();
    await a.init(_MemVault(), ConsoleAdapterLog());
    final (e, err) = await a.usageEntitlementE();
    expect(e, isNull);
    expect(err, isNotNull);
    expect(err!, contains('通道未建立'));
    await a.dispose();
  });

  test('复测 #15 项 1a：switchWorkspace 拒绝不可桥接的远程工作区（缺 identity/remoteSessionId）', () async {
    final a = ZcodeAdapter();
    await a.init(_MemVault(), ConsoleAdapterLog());
    expect(() => a.switchWorkspace({'kind': 'remote', 'workspacePath': 'D:/x'}),
        throwsA(isA<StateError>()));
    // 本地工作区：无桥时 switch 只是换目标并安排重开桥（不抛错即为目标态）
    await a.switchWorkspace({'kind': 'local', 'workspacePath': 'D:/local-proj'});
    expect(a.activeWorkspace?['workspacePath'], 'D:/local-proj');
    await a.dispose();
  });

  test('复测 #15 项 1b：uploadAttachment 拒绝缺字节的附件（ZCode 通道面只收字节）', () async {
    final a = ZcodeAdapter();
    await a.init(_MemVault(), ConsoleAdapterLog());
    expect(
        () => a.uploadAttachment(
            'sess-1', const PendingAttachment(path: 'D:/x.bin', name: 'x.bin')),
        throwsA(isA<StateError>()));
    await a.dispose();
  });
}
