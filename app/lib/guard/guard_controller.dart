import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 守听服务 Dart 面 —— legacy KeepAliveService 的 Flutter 接入层。
///
/// 平台侧（MainActivity/GuardService.kt，直迁自 legacy-android-shell）提供：
/// - MethodChannel `shorekeeper/guard`：startGuard/stopGuard/probeBridge/launchTailscale
/// - EventChannel `shorekeeper/guard/events`：chat-end / history / topic-activity / online / offline 等守听事件
///
/// SSE 话题守听、通知渠道、断线补课、anti-kill 全在原生层；Dart 只做启停、
/// URL 派生与事件消费（刷新会话列表/应用内提示）。
class GuardController {
  static const _method = MethodChannel('shorekeeper/guard');
  static const _events = EventChannel('shorekeeper/guard/events');

  final _eventsCtrl = StreamController<GuardEvent>.broadcast();
  StreamSubscription<Object?>? _sub;

  /// 平台守听事件流（广播，多监听安全）。
  Stream<GuardEvent> get events => _eventsCtrl.stream;

  /// 桥在线状态（原生 online/offline 事件投影）。
  final ValueNotifier<bool> bridgeOnline = ValueNotifier<bool>(false);

  void listen() {
    _sub ??= _events.receiveBroadcastStream().listen((data) {
      final e = GuardEvent.fromMap(data);
      switch (e.type) {
        case 'online':
          bridgeOnline.value = true;
        case 'offline':
          bridgeOnline.value = false;
      }
      _eventsCtrl.add(e);
    }, onError: (Object e) {
      debugPrint('[guard] event channel error: $e');
    });
  }

  /// 从 DSH base URL 派生 VCP 桥 SSE URL：同主机、端口 7777、`/api/events`
  /// （legacy 硬编码 `http://100.102.28.66:7777/api/events` 的可配置化）。
  /// [override] 非空时优先（设置页手动覆盖）。
  static String? deriveBridgeUrl(String? dshBaseUrl, {String? override}) {
    final o = override?.trim();
    if (o != null && o.isNotEmpty) return o;
    if (dshBaseUrl == null || dshBaseUrl.isEmpty) return null;
    final u = Uri.tryParse(dshBaseUrl);
    if (u == null || u.host.isEmpty) return null;
    return Uri(
      scheme: u.scheme == 'https' ? 'https' : 'http',
      host: u.host,
      port: 7777,
      path: '/api/events',
    ).toString();
  }

  /// 启动守听前台服务。平台通道不可用（测试/host）时静默降级。
  Future<void> start(String url) async {
    listen();
    try {
      await _method.invokeMethod('startGuard', {'url': url});
    } on MissingPluginException {
      debugPrint('[guard] startGuard: platform channel unavailable');
    } on PlatformException catch (e) {
      debugPrint('[guard] startGuard failed: ${e.code} ${e.message}');
    }
  }

  Future<void> stop() async {
    try {
      await _method.invokeMethod('stopGuard');
    } on MissingPluginException {
      // 测试/host 环境
    } on PlatformException catch (e) {
      debugPrint('[guard] stopGuard failed: ${e.code} ${e.message}');
    }
    bridgeOnline.value = false;
  }

  /// 桥探针（原生 HEAD，3s 超时；任何 HTTP 响应 = 隧道已通）。
  Future<bool> probeBridge(String host, {int port = 7777}) async {
    try {
      return await _method.invokeMethod('probeBridge', {'host': host, 'port': port})
          as bool;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 拉起 Tailscale（双发行版探测）。返回 `launched:<pkg>` 或 `missing`。
  Future<String> launchTailscale() async {
    try {
      return await _method.invokeMethod('launchTailscale') as String? ?? 'missing';
    } on MissingPluginException {
      return 'missing';
    } on PlatformException {
      return 'missing';
    }
  }

  @visibleForTesting
  void ingestForTest(GuardEvent e) => _eventsCtrl.add(e);

  void dispose() {
    _sub?.cancel();
    _eventsCtrl.close();
    bridgeOnline.dispose();
  }
}

/// 原生守听事件（chat-end / history / topic-activity / online / offline）。
class GuardEvent {
  const GuardEvent({required this.type, this.cancelled = false});

  final String type;
  final bool cancelled;

  factory GuardEvent.fromMap(Object? data) {
    if (data is Map) {
      return GuardEvent(
        type: data['type']?.toString() ?? 'unknown',
        cancelled: data['cancelled'] == true,
      );
    }
    return const GuardEvent(type: 'unknown');
  }
}
