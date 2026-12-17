/// 适配器注册表 —— 聚合三平台状态与会话流。
library;

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'adapter.dart';
import 'events.dart';
import 'models.dart';

class AdapterRegistry {
  final List<AgentAdapter> _adapters = [];
  final _eventsController = StreamController<AgentEvent>.broadcast();
  final _subs = <StreamSubscription<AgentEvent>>[];
  final _statusVersion = ValueNotifier<int>(0);

  /// UI 只读。
  UnmodifiableListView<AgentAdapter> get adapters =>
      UnmodifiableListView(_adapters);

  /// 状态变更计数（各适配器 status 变化时 +1）。
  ValueListenable<int> get statusVersion => _statusVersion;

  Stream<AgentEvent> get events => _eventsController.stream;

  void register(AgentAdapter adapter) {
    _adapters.add(adapter);
    _subs.add(adapter.events.listen(
      _eventsController.add,
      onError: (Object e) => _eventsController.addError(e),
      cancelOnError: false,
    ));
    adapter.status.addListener(_bump);
  }

  void _bump() => _statusVersion.value++;

  AgentAdapter? adapterFor(AgentPlatform platform) {
    for (final a in _adapters) {
      if (a.platform == platform) return a;
    }
    return null;
  }

  /// 跨平台统一会话列表（会话页合并展示）。
  Future<List<AgentSessionSummary>> allSessions() async {
    final out = <AgentSessionSummary>[];
    for (final a in _adapters) {
      try {
        out.addAll(await a.listSessions());
      } catch (_) {
        // 单平台失败不拖垮列表 —— 状态面板已可见。
      }
    }
    out.sort((a, b) => b.lastActiveAt.compareTo(a.lastActiveAt));
    return out;
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    for (final a in _adapters) {
      a.status.removeListener(_bump);
      await a.dispose();
    }
    _adapters.clear();
    await _eventsController.close();
    _statusVersion.dispose();
  }
}
