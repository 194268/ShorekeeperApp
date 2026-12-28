/// ZCode 配对 URL 解析 —— V1/V2 双代兼容（docs/phase0/03 §3）。
///
/// V1（Zemote 现实现）：`https://host:port/?sid=X&hash=Y&t=<10位秒|13位毫秒>`（可选 mid/name/app_version）
///   校验规则照抄 Zemote：scheme 必须 https/wss（私网段放宽 http/ws）、sid+hash 必填、t 必须可解析。
/// V2（官方 docs + 本地桌面版 asar 实证）：`https://…/remote/v4?app_version=V&sid=X&mid=M&name=N`（无 hash/t）
///   传输走 `wss://zcode.z.ai/api/v1/remote/ws2?token=…`（云 relay，token 需 z.ai JWT，60s 一次性）。
library;

/// 解析结果 —— V1 与 V2 的公共投影。
class PairUrl {
  const PairUrl._({
    required this.version,
    required this.sid,
    this.hash,
    this.t,
    this.mid,
    this.name,
    this.appVersion,
    this.host,
    this.port,
    this.scheme,
  });

  /// 1 = V1（直连/HMAC），2 = V2（云 relay）。
  final int version;
  final String sid;
  final String? hash; // V1
  final int? t; // V1：秒或毫秒时间戳
  final String? mid; // V1 可选 / V2 必有
  final String? name;
  final String? appVersion;
  final String? host; // V1：直连主机；V2：站点域名
  final int? port; // V1
  final String? scheme; // V1

  bool get isV1 => version == 1;
  bool get isV2 => version == 2;
}

/// 私网段判断（V1 明文 ws/http 放行依据，docs/phase0/04 §4.3）。
bool isPrivateHost(String host) {
  if (host == 'localhost' || host.endsWith('.local')) return true;
  final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)\.(\d+)$').firstMatch(host);
  if (m == null) return false;
  final a = int.parse(m.group(1)!);
  final b = int.parse(m.group(2)!);
  if (a == 10 || a == 127) return true;
  if (a == 192 && b == 168) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  if (a == 100 && b >= 64 && b <= 127) return true; // Tailscale CGNAT
  return false;
}

/// 双代解析；无 sid 或形状非法 → null（登录入口提示重试）。
PairUrl? tryParsePairUrl(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  final uri = Uri.tryParse(s);
  if (uri == null) return null;
  final sid = uri.queryParameters['sid'];
  if (sid == null || sid.trim().isEmpty) return null;

  final hasHash = (uri.queryParameters['hash'] ?? '').trim().isNotEmpty;
  if (uri.path.contains('/remote/v4') && !hasHash) {
    // V2：/remote/v4?app_version=&sid=&mid=&name=
    final mid = uri.queryParameters['mid'];
    if (mid == null || mid.trim().isEmpty) return null;
    return PairUrl._(
      version: 2,
      sid: sid.trim(),
      mid: mid.trim(),
      name: uri.queryParameters['name'],
      appVersion: uri.queryParameters['app_version'],
      host: uri.host.isEmpty ? null : uri.host,
      scheme: uri.scheme,
    );
  }

  // V1：?sid=&hash=&t=（t 可为 10 位秒 / 13 位毫秒）
  final hash = uri.queryParameters['hash']?.trim();
  final tRaw = uri.queryParameters['t']?.trim();
  final t = tRaw == null || tRaw.isEmpty ? null : int.tryParse(tRaw);
  if (hash == null || hash.isEmpty) return null;
  if (t == null) return null; // Zemote 规则：t 必须可解析为 Long
  final scheme = uri.scheme.toLowerCase();
  final private = isPrivateHost(uri.host);
  final schemeOk = switch (scheme) {
    'https' || 'wss' => true,
    'http' || 'ws' => private, // 明文仅私网段放行
    _ => false,
  };
  if (!schemeOk) return null;
  return PairUrl._(
    version: 1,
    sid: sid.trim(),
    hash: hash,
    t: t,
    mid: uri.queryParameters['mid'],
    name: uri.queryParameters['name'],
    appVersion: uri.queryParameters['app_version'],
    host: uri.host.isEmpty ? null : uri.host,
    port: uri.port == 0 ? null : uri.port,
    scheme: scheme,
  );
}

/// V2 云 relay 常量（docs/phase0/03 §2/§3 + 本地 asar 实证）。
class ZcodeRelayV2 {
  /// 生产站点（本地 asar `buildZCodeEndpointUrls`：`relayWsUrl = wss://<host>/api/v1/remote/ws2`）。
  static const defaultApiOrigin = 'https://zcode.z.ai';

  /// relay WS 路径（asar 实证）。
  static const relayWsPath = '/api/v1/remote/ws2';

  /// 一次性 token 有效期 60s，22 字符 Base64URL（asar schema：`^[A-Za-z0-9_-]{21}[AQgw]$`）。
  static const tokenPattern = r'^[A-Za-z0-9_-]{21}[AQgw]$';

  /// relay 错误码（asar schema `a$` 枚举）。
  static const errorCodes = [
    'AUTH_FAILED',
    'WRONG_PARAM',
    'KICKED',
    'INTERNAL',
    'DEVICE_OFFLINE',
  ];

  /// 心跳基频 5s ± 1s 抖动（契约：5 秒 ±1 秒 jitter；asar
  /// `getWebRemoteControlHeartbeatDelayMs` 同值）。
  static const heartbeatBaseMs = 5000;

  /// 独立 ACK watchdog：15s 无任何入站帧 → 判定失联（契约值）。
  static const ackWatchdog = Duration(seconds: 15);

  /// 重连退避：1s×2ⁿ 上限 30s，jitter ±20%（契约 + asar
  /// `WebRemoteControlV2RetryPolicy`）；auth_ack 后清零。
  /// KICKED：首次 2s+rand(3s) 换 token 重连一次，60s 内再踢即停。
  static const reconnectInitialMs = 1000;
  static const reconnectMaxMs = 30000;
}
