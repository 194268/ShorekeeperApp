import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

/// Android Keystore (AES/GCM) / iOS Keychain 实现。
/// v11 默认构造 = AES-GCM 存储 + RSA OAEP 密钥包裹（API 23+），无需额外选项。
/// 安全纪律：available == false 时上层必须禁用登录入口 —— 禁止降级明文。
class SecureCredentialVault implements CredentialVault {
  SecureCredentialVault();

  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<bool> get available async {
    try {
      await _storage.readAll();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> writeSecret(String namespace, String key, String plaintext) async {
    await _storage.write(key: '$namespace/$key', value: plaintext);
  }

  @override
  Future<String?> readSecret(String namespace, String key) =>
      _storage.read(key: '$namespace/$key');

  @override
  Future<void> deleteSecret(String namespace, String key) =>
      _storage.delete(key: '$namespace/$key');

  @override
  Future<void> deleteNamespace(String namespace) async {
    final all = await _storage.readAll();
    for (final k in all.keys) {
      if (k.startsWith('$namespace/')) await _storage.delete(key: k);
    }
  }

  @override
  Future<void> wipeAll() async => _storage.deleteAll();

  @override
  Future<List<String>> namespaces() async {
    final all = await _storage.readAll();
    return all.keys.map((k) => k.split('/').first).toSet().toList(growable: false);
  }
}

/// 设备元数据册（非敏感，明文 shared_preferences）——与凭据分离：
/// 凭据被清后仍能展示"请重新登录"的设备列表。
class DeviceMetaStore {
  DeviceMetaStore(this._prefs);

  final SharedPreferences _prefs;
  static const _key = 'shorekeeper.devices.v1';

  Future<List<PairedDevice>> load() async {
    final raw = _prefs.getString(_key);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map<String, dynamic>>()
          .map(_fromJson)
          .toList(growable: false);
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<PairedDevice> devices) async {
    final enc = jsonEncode(devices.map(_toJson).toList());
    await _prefs.setString(_key, enc);
  }

  Map<String, dynamic> _toJson(PairedDevice d) => {
        'id': d.id,
        'platform': d.platform.name,
        'label': d.label,
        'addedAt': d.addedAt.toIso8601String(),
        'lastUsedAt': d.lastUsedAt?.toIso8601String(),
        'lastConnectedAt': d.lastConnectedAt?.toIso8601String(),
        'credentialInvalid': d.credentialInvalid,
      };

  PairedDevice _fromJson(Map<String, dynamic> j) => PairedDevice(
        id: j['id'] as String,
        platform: AgentPlatform.values
            .firstWhere((p) => p.name == j['platform'], orElse: () => AgentPlatform.dsh),
        label: j['label'] as String? ?? '未命名设备',
        addedAt: DateTime.tryParse(j['addedAt'] as String? ?? '') ?? DateTime.now(),
        lastUsedAt: DateTime.tryParse(j['lastUsedAt'] as String? ?? ''),
        lastConnectedAt: DateTime.tryParse(j['lastConnectedAt'] as String? ?? ''),
        credentialInvalid: j['credentialInvalid'] == true,
      );
}
