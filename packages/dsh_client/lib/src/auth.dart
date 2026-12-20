/// token 登录 —— 303 + Set-Cookie 捕获。
///
/// 引擎换代（崩溃重启）后旧 token 立即 401：恢复失败必须引导用户重新取横幅 token。
library;

import 'dart:async';

import 'package:http/http.dart' as http;

import 'launch_url.dart';

class DshAuthException implements Exception {
  DshAuthException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() =>
      'DshAuthException(${statusCode ?? '—'}): $message';
}

class DshAuthSession {
  DshAuthSession({required this.cookieName, required this.cookieValue});

  /// `dsh-auth-<base64url(sha256(authority))>`
  final String cookieName;
  final String cookieValue;

  /// 直接落保险库的整串形态。
  String get headerValue => '$cookieName=$cookieValue';
}

/// `GET <base>/`（不跟随重定向），捕获 Set-Cookie。两种形态同一入口：
/// - 直连：`/?token=X` → 303 + cookie；401 = token 失效/换代。
/// - 网关（dshgo，无 token）：浏览器式 `Accept: text/html` 根请求 → dshgo 自动完成
///   上游 token 登录 → 303 + cookie（2026-12-20 实测，cookie 30 天）；
///   401 = 该地址没有网关自动鉴权（裸 DSH），需改用带 token 的直连地址。
/// ⚠ followRedirects 必须为 false：dart:io 默认跟随 303 到无 cookie 的 `/` 会得到
/// 二跳 401，掩盖真实登录成功（活体踩坑实证）。
Future<DshAuthSession> loginWithToken(DshLaunchUrl launch,
    {http.Client? client, required FutureOr<void> Function() onReject}) async {
  final owned = client == null;
  final c = client ?? http.Client();
  try {
    final req = http.Request('GET', launch.loginUri)
      ..followRedirects = false
      ..headers['accept'] = 'text/html,application/xhtml+xml,*/*';
    final resp = await c
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode == 401) {
      await onReject();
      throw DshAuthException(
          launch.hasToken
              ? 'launch token rejected (stale token or wrong host)'
              : 'gateway auth required (no dshgo auto-login at this address)',
          statusCode: 401);
    }
    if (resp.statusCode != 303 && resp.statusCode != 302) {
      throw DshAuthException('unexpected login status ${resp.statusCode}',
          statusCode: resp.statusCode);
    }
    final setCookie = resp.headers['set-cookie'];
    if (setCookie == null || setCookie.isEmpty) {
      throw DshAuthException('login succeeded without Set-Cookie');
    }
    // http 包把多个 Set-Cookie 合并进一个 header（逗号分隔）——取含 dsh-auth- 的首段。
    final first = setCookie
        .split(RegExp(r',(?=[^;]+?=)'))
        .map((s) => s.trim())
        .firstWhere((s) => s.startsWith('dsh-auth-'), orElse: () => setCookie);
    final nameValue = first.split(';').first.trim();
    final eq = nameValue.indexOf('=');
    if (eq <= 0) throw DshAuthException('malformed Set-Cookie: $first');
    return DshAuthSession(
      cookieName: nameValue.substring(0, eq),
      cookieValue: nameValue.substring(eq + 1),
    );
  } on TimeoutException {
    throw DshAuthException('login timeout');
  } finally {
    if (owned) c.close();
  }
}
