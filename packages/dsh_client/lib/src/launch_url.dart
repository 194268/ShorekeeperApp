/// DSH 接入地址解析 —— 两种形态（用户只需填第一种）：
///
/// 1. **网关地址（dshgo，默认）**：`http://100.102.28.66:3081` —— 无 token。
///    dshgo 转发端口对浏览器式根请求（`Accept: text/html`）自动完成上游
///    token 登录并下发 30 天 cookie（实测 303 + Set-Cookie），App 据此免 token 连接；
///    DSH 重启导致上游 token 换代时重新走一次即可。
/// 2. **直连地址（兼容）**：`http://host:port/?token=…`（引擎横幅形态，非网关场景）。
library;

/// DSH 接入 URL：base + 可选 token。
class DshLaunchUrl {
  const DshLaunchUrl({required this.base, this.token});

  /// 形如 `http://100.102.28.66:3081`（无尾斜杠）。
  final Uri base;

  /// 直连形态才有；网关形态为 null。
  final String? token;

  bool get hasToken => token != null && token!.isNotEmpty;

  /// 解析失败返回 null：scheme 非 http(s) 或无 host。
  /// 无 token 的裸地址也合法（网关形态）。
  static DshLaunchUrl? tryParse(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    // 容错：用户漏写 scheme 时默认 http
    final normalized = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(s)
        ? s
        : 'http://$s';
    final Uri uri;
    try {
      uri = Uri.parse(normalized);
    } on FormatException {
      return null;
    }
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    final token = uri.queryParameters['token'];
    // 重建干净 baseUrl（replace(queryParameters:{}) 会留尾随 '?'）
    return DshLaunchUrl(
      base: Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        path: '/',
      ),
      token: (token == null || token.isEmpty) ? null : token,
    );
  }

  /// 登录入口 URL（直连形态：带 token；网关形态：裸根路径）。
  Uri get loginUri => hasToken
      ? base.replace(path: '/', queryParameters: {'token': token!}, fragment: null)
      : base.replace(path: '/', fragment: null);

  /// 规范化 base URL 字符串（无尾斜杠）—— 持久化与展示用。
  String get baseUrlString =>
      base.toString().replaceFirst(RegExp(r'/$'), '');

  String get authority => '${base.host}:${base.port}';
}
