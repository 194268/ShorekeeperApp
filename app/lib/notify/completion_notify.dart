import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

/// 回复完成提醒（复测 #12 新功能）。
///
/// 三平台触发源与各自的边界（均实证于现有事件面）：
/// - **DSH**：follow 投影的 `assistant/message` → [TextDelta]（整段消息文本）。
///   流式结束没有显式帧 → 用「同一会话 3.5s 无新文本」的空闲阈值判完成，
///   顺带把一条回复里的多段消息合并成一次提醒；
/// - **ZCode**：V4 turnHeader / assistantText 终态 → [SessionStateEvent]
///   completed/cancelled/error（1.5s 去抖：同一轮里行终态与轮终态会先后到达）；
/// - **VCP**：原生 GuardService 的 `chat-end`（[noteVcpChatEnd] 注入）。
///   后台系统通知由原生「回复提醒」通道负责（isForeground 抑制），Dart 侧
///   只在前台弹应用内横幅，**不重复发系统通知**；
/// - **AG**：网页面内完成，App 事件面无回复流 → 不接入（如实边界）。
///
/// 防误报：`SessionStateEvent(completed)` 在 ZCode 会话订阅回放时也会发
/// （打开一个已完成的历史会话）—— 用「10 分钟内有活动迹象（running /
/// 任何增量）」做闸门，回放的历史终态没有前置活动 → 不提醒。
///
/// 行为：前台 = 顶部横幅 + 震动 + 提示音（应用内提醒）；
/// 后台 = 系统通知（DSH/ZCode 走 [systemNotify] 回调 → 原生
/// `shorekeeper/reply_notify` 通道；VCP 由原生守听直接负责）。
/// 总开关 [enabled]（设置页可关）关闭时全部静默。
class CompletionNotify with WidgetsBindingObserver {
  CompletionNotify({
    required AdapterRegistry registry,
    Future<void> Function(String platform, String title, String body)?
        systemNotify,
  })  : _registry = registry,
        _systemNotify = systemNotify;

  final AdapterRegistry _registry;
  final Future<void> Function(String platform, String title, String body)?
      _systemNotify;

  /// 总开关（设置持久化由 AppController 负责）。
  bool enabled = true;

  AppLifecycleState _lifecycle = AppLifecycleState.resumed;
  final StreamController<ReplyCompletion> _banners =
      StreamController<ReplyCompletion>.broadcast();
  final List<StreamSubscription<AgentEvent>> _subs = [];
  final Map<String, Timer> _dshIdle = {};
  final Map<String, Timer> _statusDebounce = {};
  final Map<String, DateTime> _lastActivity = {};
  final Map<String, String> _lastNotified = {};
  bool _wired = false;

  /// 前台横幅流（AppRoot 渲染）。
  Stream<ReplyCompletion> get banners => _banners.stream;

  /// VCP 桥 SSE 守听判定前台的方式与 Dart 不同（原生 isForeground），
  /// VCP 一律只出横幅、不出系统通知（后台由原生守听通知），见类注释。
  void noteVcpChatEnd({bool cancelled = false}) {
    _fire(_PlatformLabel.vcp, '黑海岸', cancelled ? '回复已中止' : '回复完成',
        vcpLike: true);
  }

  void start() {
    if (_wired) return;
    _wired = true;
    WidgetsBinding.instance.addObserver(this);
    for (final adapter in _registry.adapters) {
      final platform = adapter.platform;
      _subs.add(adapter.events.listen((e) => _onEvent(platform, e)));
    }
  }

  Future<void> stop() async {
    _disposed = true;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    for (final t in [..._dshIdle.values, ..._statusDebounce.values]) {
      t.cancel();
    }
    _dshIdle.clear();
    _statusDebounce.clear();
    WidgetsBinding.instance.removeObserver(this);
    _wired = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
  }

  bool get _foreground => _lifecycle == AppLifecycleState.resumed;

  void _onEvent(AgentPlatform platform, AgentEvent e) {
    if (!enabled) return;
    final key = '${platform.name}/${e.sessionId}';
    switch (e) {
      case TextDelta _:
        _lastActivity[key] = DateTime.now();
        if (platform == AgentPlatform.dsh) {
          // DSH 完成判据：同一会话 3.5s 无新 assistant 文本
          _dshIdle[key]?.cancel();
          _dshIdle[key] = Timer(const Duration(milliseconds: 3500), () {
            if (!enabled || _disposed) return;
            _fire(_platformLabel(platform), 'DSH 会话', '回复完成',
                body: _snippetOf(e.delta));
          });
        }
      case ThinkingDelta _:
      case ToolCallEvent _:
        _lastActivity[key] = DateTime.now();
      case SessionStateEvent status:
        if (status.status == SessionStatus.running) {
          _lastActivity[key] = DateTime.now();
          break;
        }
        if (status.status != SessionStatus.completed &&
            status.status != SessionStatus.cancelled &&
            status.status != SessionStatus.error) {
          break;
        }
        // 闸门：10 分钟内有活动迹象才提醒（滤掉订阅回放的历史终态）
        final last = _lastActivity[key];
        if (last == null ||
            DateTime.now().difference(last) > const Duration(minutes: 10)) {
          break;
        }
        // 去抖：同一轮的行终态 + 轮终态合并成一次
        _statusDebounce[key]?.cancel();
        _statusDebounce[key] = Timer(const Duration(milliseconds: 1500), () {
          if (!enabled || _disposed) return;
          final label = switch (status.status) {
            SessionStatus.completed => '回复完成',
            SessionStatus.cancelled => '回复已中止',
            _ => '回复失败',
          };
          _fire(_platformLabel(platform), status.title ?? '会话', label);
        });
      default:
        break;
    }
  }

  String _snippetOf(String text) {
    final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length <= 80 ? t : '${t.substring(0, 80)}…';
  }

  String _platformLabel(AgentPlatform p) => switch (p) {
        AgentPlatform.dsh => 'DSH',
        AgentPlatform.zcode => 'ZCode',
        AgentPlatform.antigravity => 'AG',
      };

  void _fire(String platform, String title, String status,
      {String? body, bool vcpLike = false}) {
    // 同一会话同一状态 2.5s 内不重复（多源触发的兜底去重）
    final dedupeKey = '$platform/$title/$status';
    final now = DateTime.now();
    final last = _lastNotified[dedupeKey];
    if (last != null && now.difference(DateTime.parse(last)) <
        const Duration(milliseconds: 2500)) {
      return;
    }
    _lastNotified[dedupeKey] = now.toIso8601String();

    if (_foreground) {
      // 应用内提醒：横幅（AppRoot 渲染）+ 震动 + 提示音
      HapticFeedback.mediumImpact();
      SystemSound.play(SystemSoundType.alert);
      _banners.add(ReplyCompletion(
        platform: platform,
        title: title,
        status: status,
        snippet: body,
      ));
    } else if (!vcpLike) {
      // 后台系统通知（VCP 由原生守听负责，避免双份）
      final f = _systemNotify;
      if (f != null) {
        unawaited(f(platform, title, '$status${body == null || body.isEmpty ? '' : '\n$body'}')
            .catchError((Object _) {}));
      }
    }
  }

  bool _disposed = false;
}

class _PlatformLabel {
  static const vcp = 'VCP';
}

/// 应用内横幅数据。
class ReplyCompletion {
  const ReplyCompletion({
    required this.platform,
    required this.title,
    required this.status,
    this.snippet,
  });

  final String platform;
  final String title;
  final String status;
  final String? snippet;
}
