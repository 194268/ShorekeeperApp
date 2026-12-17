/// 凭据保险库抽象（硬性要求：加密存储 + 自动恢复）。
///
/// Android 实现走 flutter_secure_storage（底层 Android Keystore AES/GCM）；
/// iOS 走 Keychain。测试用 [InMemoryVault]。
/// 安全纪律：`available == false` 时登录入口必须禁用 —— 禁止降级为明文落盘。
library;

/// 命名空间约定：`<platform>/<deviceId>`，如 `dsh/3f2a…`、`zcode/9c1b…`。
/// 键约定：
/// - DSH:  `cookie`（dsh-auth-* 的完整 cookie 值）、`token`（启动 token）、`baseUrl`
/// - ZCode: `pairUrl`（配对 URL 整串密文）、`sid`、`hash`、`mid`
/// - AG:   `instanceUrl`、`cookieJar`（序列化 cookie）
abstract class CredentialVault {
  /// 加密底层是否可用（Keystore/Keychain 就绪）。
  Future<bool> get available;

  Future<void> writeSecret(String namespace, String key, String plaintext);
  Future<String?> readSecret(String namespace, String key);
  Future<void> deleteSecret(String namespace, String key);

  /// 删除整个命名空间（单设备登出）。
  Future<void> deleteNamespace(String namespace);

  /// 「清除所有凭据」入口 —— 彻底删除全部密文。
  Future<void> wipeAll();

  /// 列出已有命名空间（启动恢复时枚举设备）。
  Future<List<String>> namespaces();
}

class InMemoryVault implements CredentialVault {
  final Map<String, Map<String, String>> _store = {};

  @override
  Future<bool> get available async => true;

  @override
  Future<void> writeSecret(String namespace, String key, String plaintext) async {
    _store.putIfAbsent(namespace, () => {})[key] = plaintext;
  }

  @override
  Future<String?> readSecret(String namespace, String key) async =>
      _store[namespace]?[key];

  @override
  Future<void> deleteSecret(String namespace, String key) async =>
      _store[namespace]?.remove(key);

  @override
  Future<void> deleteNamespace(String namespace) async => _store.remove(namespace);

  @override
  Future<void> wipeAll() async => _store.clear();

  @override
  Future<List<String>> namespaces() async => _store.keys.toList(growable: false);
}
