/// 启动 URL 解析 —— `http://host:port/?token=…`（引擎就绪时 stdout 的横幅格式）。
library;

/// 非空 token query 的 DSH 启动 URL。
class DshLaunchUrl {
  const DshLaunchUrl({required this.base, required this.token});

  /// 形如 `http://127.0.0.1:3080`（无尾斜杠）。
  final Uri base;
  final String token;

  /// 解析失败返回 null：缺 token、scheme 非 http(s)。
  static DshLaunchUrl? tryParse(String raw) {
    final Uri uri;
    try {
      uri = Uri.parse(raw.trim());
    } on FormatException {
      return null;
    }
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    final token = uri.queryParameters['token'];
    if (token == null || token.isEmpty) return null;
    // 重建干净 baseUrl（replace(queryParameters:{}) 会留尾随 '?'）
    return DshLaunchUrl(
      base: Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        path: '/',
      ),
      token: token,
    );
  }

  /// 登录入口 URL。
  Uri get loginUri => base.replace(
      path: '/', queryParameters: {'token': token}, fragment: null);

  String get authority => '${base.host}:${base.port}';
}
