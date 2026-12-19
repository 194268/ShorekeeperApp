/// ZCode z.ai OAuth 登录（docs/phase0/09 —— 官方 Web 远控前端 bundle 现场
/// 提取 + 双端点活体验证 2026-12-20）。
///
/// 流程：authorize（浏览器/Custom Tabs 完成登录）→ 回调
/// `https://zcode.z.ai/web-remote/callback?state=…&code=…` →
/// `POST /api/v1/oauth/token`（JSON：provider/code/redirect_uri/state）→
/// `data.token` 即云 relay 用的 zcode JWT（浏览器 localStorage 键 `zcodejwttoken`）。
///
/// 常量全部来自生产 bundle（VITE_* 已内联），无 PKCE（bundle 无 code_verifier）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// OAuth 端点与客户端常量（生产 bundle 实证）。
class ZcodeOAuth {
  ZcodeOAuth._();

  /// z.ai 授权端点（`VITE_ZAI_OAUTH_ORIGIN` 默认 `https://chat.z.ai`）。
  static const authorizeUrl = 'https://chat.z.ai/api/oauth/authorize';

  /// token 交换端点（挂在 zcode 站点上）。
  static const tokenUrl = 'https://zcode.z.ai/api/v1/oauth/token';

  /// 公开 client_id（`VITE_ZAI_OAUTH_CLIENT_ID` 默认值）。
  static const clientId = 'client_P8X5CMWmlaRO9gyO-KSqtg';

  /// 官方回调（redirect_uri 服务端校验白名单项；App 无法注册自有回调）。
  static const redirectUri = 'https://zcode.z.ai/web-remote/callback';

  /// relay 的 JWT（浏览器 localStorage 键名，供用户手工提取时对照）。
  static const jwtStorageKey = 'zcodejwttoken';

  /// 构建 authorize URL（参数顺序照 bundle：redirect_uri/response_type/
  /// client_id/state）。
  static Uri buildAuthorizeUrl({required String state, String? redirectUriOverride}) {
    final q = Uri(queryParameters: {
      'redirect_uri': redirectUriOverride ?? redirectUri,
      'response_type': 'code',
      'client_id': clientId,
      'state': state,
    }).query;
    return Uri.parse('$authorizeUrl?$q');
  }

  /// 解析回调 URL（/web-remote/callback?state=&code=|authCode=|error=），
  /// 与官方 parseCallbackParams 同款：code 优先，authCode 兜底，error 透传。
  static OAuthCallback? parseCallbackUri(String raw) {
    final u = Uri.tryParse(raw);
    if (u == null) return null;
    final state = (u.queryParameters['state'] ?? '').trim();
    if (state.isEmpty) return null; // 官方实现：缺 state 直接抛错
    final code = (u.queryParameters['code'] ?? u.queryParameters['authCode'] ?? '')
        .trim();
    final error = (u.queryParameters['error'] ?? '').trim();
    return OAuthCallback(state: state, code: code.isEmpty ? null : code,
        error: error.isEmpty ? null : error);
  }
}

class OAuthCallback {
  const OAuthCallback({required this.state, this.code, this.error});
  final String state;
  final String? code;
  final String? error;
}

/// token 交换结果（官方 M0t 解析投影）。
class OAuthTokenSet {
  const OAuthTokenSet({
    required this.zcodeJwtToken,
    required this.accessToken,
    required this.userId,
    required this.username,
    required this.displayName,
    this.expiresAt,
  });

  /// `data.token` —— 云 relay / remote token 接口的 Bearer JWT。
  final String zcodeJwtToken;

  /// `data.zai.access_token`（provider=bigmodel 时在 data.bigmodel）。
  final String accessToken;
  final String userId;
  final String username;
  final String displayName;
  final DateTime? expiresAt;
}

class ZcodeOAuthException implements Exception {
  ZcodeOAuthException(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => 'ZcodeOAuthException($code): $message';
}

/// token 端点 HTTP 抓手（测试可注入假实现）。
typedef OAuthHttpFetcher = Future<Map<String, dynamic>> Function(
    Uri url, Map<String, dynamic> body, Duration timeout);

/// OAuth token 交换客户端（HTTP 可注入供测试）。
class ZcodeOAuthClient {
  ZcodeOAuthClient({
    this.tokenEndpoint = ZcodeOAuth.tokenUrl,
    OAuthHttpFetcher? fetcher,
    this.timeout = const Duration(seconds: 15),
  }) : _fetcher = fetcher ?? _defaultFetcher;

  final String tokenEndpoint;
  final Duration timeout;
  final OAuthHttpFetcher _fetcher;

  /// 用回调 code 换 token（官方 exchangeToken 同款请求体）。
  Future<OAuthTokenSet> exchangeToken({
    required String code,
    required String state,
    String provider = 'zai',
    String? redirectUri,
  }) async {
    final body = {
      'provider': provider,
      'code': code,
      'redirect_uri': redirectUri ?? ZcodeOAuth.redirectUri,
      'state': state,
    };
    final j = await _fetcher(Uri.parse(tokenEndpoint), body, timeout);
    // 官方 M0t：code!==0 → msg；data.token 缺失 → 报错
    if (j['code'] != 0) {
      throw ZcodeOAuthException(
          j['msg']?.toString().trim().isNotEmpty == true
              ? j['msg'].toString().trim()
              : 'OAuth token exchange failed',
          code: j['code'] is int ? j['code'] as int : null);
    }
    final data = j['data'];
    if (data is! Map<String, dynamic>) {
      throw ZcodeOAuthException('Token exchange response missing data');
    }
    final jwt = data['token']?.toString().trim() ?? '';
    if (jwt.isEmpty) {
      throw ZcodeOAuthException('Token exchange response missing data.token');
    }
    final providerData = data[provider];
    final accessToken = providerData is Map<String, dynamic>
        ? providerData['access_token']?.toString().trim() ?? ''
        : '';
    if (accessToken.isEmpty) {
      throw ZcodeOAuthException(
          'Token exchange response missing data.$provider.access_token');
    }
    final user = data['user'];
    final u = user is Map<String, dynamic> ? user : const <String, dynamic>{};
    final expiresIn = data['expires_in'];
    return OAuthTokenSet(
      zcodeJwtToken: jwt,
      accessToken: accessToken,
      userId: u['id']?.toString() ?? 'unknown',
      username: u['username']?.toString() ?? 'user',
      displayName: u['displayName']?.toString() ?? 'User',
      expiresAt: expiresIn is num && expiresIn > 0
          ? DateTime.now().add(Duration(milliseconds: (expiresIn * 1000).toInt()))
          : null,
    );
  }

  static Future<Map<String, dynamic>> _defaultFetcher(
      Uri url, Map<String, dynamic> body, Duration timeout) async {
    final client = HttpClient();
    client.connectionTimeout = timeout;
    try {
      final req = await client.postUrl(url).timeout(timeout);
      req.headers.set('content-type', 'application/json');
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw ZcodeOAuthException(
            'OAuth token exchange failed with HTTP ${res.statusCode}');
      }
      final j = jsonDecode(text);
      return j is Map<String, dynamic> ? j : <String, dynamic>{};
    } on SocketException catch (e) {
      throw ZcodeOAuthException('网络不可达：${e.message}');
    } on TimeoutException {
      throw ZcodeOAuthException('OAuth 交换超时');
    } on FormatException {
      throw ZcodeOAuthException('OAuth 响应非 JSON');
    } finally {
      client.close(force: true);
    }
  }
}
