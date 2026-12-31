import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

/// 回复完成提醒（复测 #12 新功能，复测 #13 按真机体验优化）。
///
/// 三平台触发源与各自的边界（均实证于现有事件面）：
/// - **DSH**：`turn/end` 事件 → [SessionStateEvent] completed/cancelled/error
///   （复测 #13 根因修复：引擎事件是**确定性**终态；旧实现只靠 3.5s 文本
///   空闲猜完成 —— 回合中工具调用一超过 3.5s 就误报「回复完成」）。
///   空闲判据保留为**兜底**，但仅用于「从未见过 turn/end」的会话（引擎
///   版本差异），且工具/思考活动会重置计时，避免回合中误报；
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
/// 行为：前台 = 顶部横幅 + 震动 + 提示音（应用内提醒；横幅带 sessionId，
/// 点按可跳转对应平台会话——AppRoot 接线）；后台 = 系统通知（DSH/ZCode 走
/// [systemNotify] 回调 → 原生 `shorekeeper/reply_notify` 通道，点击拉起
/// App；VCP 由原生守听直接负责）。总开关 [enabled]（设置页可关）关闭时
/// 全部静默。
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

  /// 复测 #13：见过 turn/end（确定性终态）的 DSH 会话不再走空闲猜测。
  final Set<String> _dshTurnEndSeen = {};

  /// 每会话最近一次 assistant 文本（横幅摘要用；DSH 的 TextDelta 是整段
  /// 消息文本，直接取末段尾部即可，旧实现只显示最后一个小分片）。
  final Map<String, String> _lastText = {};

  /// 每会话标题（SessionStateEvent 带 title 时刷新；完成事件不带标题时回填）。
  final Map<String, String> _titles = {};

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
    for (final t in _dshIdle.values) {
      t.cancel();
    }
    _dshIdle.clear();
    for (final t in _statusDebounce.values) {
      t.cancel();
    }
    _statusDebounce.clear();
    WidgetsBinding.instance.removeObserver(this);
    _wired = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
  }

  bool get _foreground => _lifecycle == AppLifecycleState.resumed;

  void _resetDshIdle(String key) {
    _dshIdle[key]?.cancel();
    _dshIdle[key] = Timer(const Duration(milliseconds: 3500), () {
      if (!enabled || _disposed) return;
      // 兜底判完成：仅限没见过 turn/end 的会话（见过 = 确定性事件会来）
      if (_dshTurnEndSeen.contains(key)) return;
      _fire(_platformLabel(AgentPlatform.dsh), _titles[key] ?? 'DSH 会话',
          '回复完成',
          sessionId: key.split('/').last,
          body: _snippetOf(_lastText[key] ?? ''));
    });
  }

  void _onEvent(AgentPlatform platform, AgentEvent e) {
    if (!enabled) return;
    final key = '${platform.name}/${e.sessionId}';
    switch (e) {
      case TextDelta _:
        _lastActivity[key] = DateTime.now();
        // 复测 #13：记住整段消息文本尾部作摘要（旧实现只截最后一个流分片，
        // 横幅上是一截断句）。
        final t = e.delta.trim();
        if (t.isNotEmpty) _lastText[key] = t;
        if (platform == AgentPlatform.dsh) {
          // 兜底完成判据：3.5s 无新文本
          _resetDshIdle(key);
        }
      case ThinkingDelta _:
        _lastActivity[key] = DateTime.now();
        // 复测 #13：思考也是回合内活动 —— 重置 DSH 兜底计时（旧实现只认
        // 文本，长思考 >3.5s 误报「回复完成」）
        if (platform == AgentPlatform.dsh &&
            !_dshTurnEndSeen.contains(key)) {
          _resetDshIdle(key);
        }
      case ToolCallEvent _:
        _lastActivity[key] = DateTime.now();
        // 复测 #13：工具执行也是回合内活动（工具跑 30s 旧实现必误报）
        if (platform == AgentPlatform.dsh &&
            !_dshTurnEndSeen.contains(key)) {
          _resetDshIdle(key);
        }
      case SessionStateEvent status:
        if (status.title != null && status.title!.isNotEmpty) {
          _titles[key] = status.title!;
        }
        if (platform == AgentPlatform.dsh) {
          if (status.status == SessionStatus.completed ||
              status.status == SessionStatus.cancelled ||
              status.status == SessionStatus.error) {
            _dshTurnEndSeen.add(key); // 确定性终态可用 → 停用空闲猜测
          }
        }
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
          _fire(_platformLabel(platform), status.title ?? _titles[key] ?? '会话',
              label,
              sessionId: e.sessionId,
              body: _snippetOf(_lastText[key] ?? ''));
        });
      default:
        break;
    }
  }

  String _snippetOf(String text) {
    final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return '';
    return t.length <= 80 ? t : '${t.substring(0, 80)}…';
  }

  String _platformLabel(AgentPlatform p) => switch (p) {
        AgentPlatform.dsh => 'DSH',
        AgentPlatform.zcode => 'ZCode',
        AgentPlatform.antigravity => 'AG',
        AgentPlatform.vcp => 'VCP',
      };

  void _fire(String platform, String title, String status,
      {String? body, String? sessionId, bool vcpLike = false}) {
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
      // 应用内提醒：横幅（AppRoot 渲染，点按跳转对应会话）+ 震动 + 提示音
      HapticFeedback.mediumImpact();
      SystemSound.play(SystemSoundType.alert);
      _banners.add(ReplyCompletion(
        platform: platform,
        title: title,
        status: status,
        snippet: body == null || body.isEmpty ? null : body,
        sessionId: sessionId,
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
    this.sessionId,
  });

  final String platform;
  final String title;
  final String status;
  final String? snippet;

  /// 复测 #13：横幅点按跳转用（VCP 为 null —— VCP 页面无会话深链）。
  final String? sessionId;
}
