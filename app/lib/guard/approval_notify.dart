import 'dart:async';

import 'package:flutter/services.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

/// 审批通知栏快捷操作（Phase 4 遗留项收口）。
///
/// 各适配器的 `ApprovalRequestEvent` → 系统通知（允许/拒绝两颗按钮）
/// → 用户点按 → 原生回投 `respond` → 此处分发到来源适配器的
/// [AgentAdapter.respondApproval]。载荷形状：requestId + options 的
/// optionId/label 都来自统一事件流，无猜测字段。事件按适配器分别订阅
/// （AgentEvent 本身不带 platform）。
class ApprovalNotify {
  ApprovalNotify(this.registry);

  static const _channel = MethodChannel('shorekeeper/approvals');

  final AdapterRegistry registry;
  final Map<String, _PendingApproval> _pending = {};
  final List<StreamSubscription<AgentEvent>> _subs = [];
  bool _wired = false;

  void start() {
    if (_wired) return;
    _wired = true;
    _channel.setMethodCallHandler(_onNative);
    // 注册发生在 AppController.init 内、start 之前 —— 此处快照即可
    for (final adapter in registry.adapters) {
      final platform = adapter.platform;
      _subs.add(adapter.events.listen((e) => _onEvent(platform, e)));
    }
  }

  Future<void> stop() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    _channel.setMethodCallHandler(null);
    _wired = false;
  }

  void _onEvent(AgentPlatform platform, AgentEvent e) {
    if (e is ApprovalRequestEvent) {
      final options = e.options;
      if (options.isEmpty) return; // 无选项的审批只能进 App 处理
      _pending[e.requestId] = _PendingApproval(platform, e);
      _channel.invokeMethod<void>('show', {
        'requestId': e.requestId,
        'title': e.title,
        'body': e.body,
        'platform': platform.name,
        'options': [
          for (final o in options.take(2))
            {'optionId': o.optionId, 'label': o.label},
        ],
      }).catchError((Object _) => null);
    } else if (e is SessionStateEvent) {
      // 会话进入终态时撤下该会话的审批通知（审批可能已被桌面端处理）
      for (final p in _pending.values) {
        if (p.event.sessionId == e.sessionId &&
            (e.status == SessionStatus.completed ||
                e.status == SessionStatus.cancelled ||
                e.status == SessionStatus.error)) {
          _dismiss(p.event.requestId);
        }
      }
    }
  }

  Future<dynamic> _onNative(MethodCall call) async {
    if (call.method == 'respond') {
      final requestId = call.arguments['requestId']?.toString() ?? '';
      final optionId = call.arguments['optionId']?.toString() ?? '';
      final p = _pending.remove(requestId);
      if (p == null) return null;
      final adapter = registry.adapterFor(p.platform);
      if (adapter != null) {
        try {
          final opt =
              p.event.options.where((o) => o.optionId == optionId).firstOrNull ??
                  ApprovalOption(
                      optionId: optionId, label: '', kind: ApprovalKind.allowOnce);
          await adapter.respondApproval(requestId, opt);
        } catch (_) {
          // 审批可能已过期（waterfall cancel）；静默
        }
      }
      await _dismiss(requestId);
    }
    return null;
  }

  Future<void> _dismiss(String requestId) async {
    _pending.remove(requestId);
    try {
      await _channel.invokeMethod<void>('cancel', {'requestId': requestId});
    } on MissingPluginException {
      // host 环境（测试）无原生端
    } catch (_) {}
  }
}

class _PendingApproval {
  _PendingApproval(this.platform, this.event);
  final AgentPlatform platform;
  final ApprovalRequestEvent event;
}

extension _FirstOrNullX<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
