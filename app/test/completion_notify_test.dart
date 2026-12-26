import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/notify/completion_notify.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

/// 回复完成提醒（复测 #12）单元测试：
/// DSH 空闲判完成 / ZCode 终态去抖 + 订阅回放防误报 / 开关 / 前后台分流。
void main() {
  testWidgets('CompletionNotify 三平台触发与防误报', (tester) async {
    final dsh = _FakeAdapter(AgentPlatform.dsh);
    final zcode = _FakeAdapter(AgentPlatform.zcode);
    final registry = AdapterRegistry()
      ..register(dsh)
      ..register(zcode);

    final systemNotifies = <String>[];
    final n = CompletionNotify(
      registry: registry,
      systemNotify: (platform, title, body) async {
        systemNotifies.add('$platform|$title|$body');
      },
    );
    n.start();
    addTearDown(n.stop);

    final banners = <ReplyCompletion>[];
    final sub = n.banners.listen(banners.add);
    addTearDown(sub.cancel);

    // ── 1. ZCode 订阅回放的历史终态（无前置活动）→ 不提醒 ──
    dsh.emit(SessionStateEvent('old', status: SessionStatus.completed));
    await tester.pump(const Duration(milliseconds: 1800));
    expect(banners, isEmpty, reason: '回放终态没有 10 分钟内的活动迹象，必须被闸门拦下');

    // ── 2. ZCode 活动后完成 → 1.5s 去抖后一次横幅 ──
    zcode.emit(TextDelta('z1', '你好')); // zcode 活动
    zcode.emit(SessionStateEvent('z1',
        status: SessionStatus.completed, title: '重构任务'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(banners, isEmpty, reason: '去抖窗口内不应立即发');
    await tester.pump(const Duration(milliseconds: 1600));
    expect(banners.length, 1, reason: '活动→完成应恰好一次提醒');
    expect(banners.first.platform, 'ZCode');
    expect(banners.first.title, '重构任务');
    expect(banners.first.status, '回复完成');

    // ── 3. 同会话同状态 2.5s 内重复事件 → 不重复提醒 ──
    zcode.emit(SessionStateEvent('z1',
        status: SessionStatus.completed, title: '重构任务'));
    zcode.emit(TextDelta('z1', 'again')); // 刷新活动
    await tester.pump(const Duration(milliseconds: 1600));
    expect(banners.length, 1);

    // ── 4. DSH 空闲 3.5s 判完成 → 横幅 + 摘要 ──
    dsh.emit(TextDelta('d1', '这是一条 DSH 回复的正文'));
    await tester.pump(const Duration(milliseconds: 3000));
    expect(banners.length, 1, reason: '空闲阈值未到不发');
    await tester.pump(const Duration(milliseconds: 1200));
    expect(banners.length, 2);
    expect(banners.last.platform, 'DSH');
    expect(banners.last.snippet, contains('DSH 回复'));

    // ── 5. 总开关关闭 → 全静默 ──
    final before = banners.length;
    n.enabled = false;
    zcode.emit(TextDelta('z2', '活动'));
    zcode.emit(SessionStateEvent('z2',
        status: SessionStatus.completed, title: '被关闭的会话'));
    await tester.pump(const Duration(milliseconds: 2000));
    expect(banners.length, before);
    n.enabled = true;

    // ── 6. 后台 → 系统通知回调（而非横幅）──
    n.didChangeAppLifecycleState(AppLifecycleState.paused);
    zcode.emit(TextDelta('z3', '后台活动'));
    zcode.emit(SessionStateEvent('z3',
        status: SessionStatus.completed, title: '后台会话'));
    await tester.pump(const Duration(milliseconds: 2000));
    expect(banners.length, before, reason: '后台不出横幅');
    expect(systemNotifies, isNotEmpty, reason: '后台应走系统通知回调');
    expect(systemNotifies.last, contains('ZCode'));
    expect(systemNotifies.last, contains('后台会话'));
  });

  testWidgets('VCP chat-end：前台横幅，不进系统通知', (tester) async {
    final registry = AdapterRegistry();
    final n = CompletionNotify(
      registry: registry,
      systemNotify: (p, t, b) async =>
          fail('VCP 后台通知由原生守听负责，Dart 侧不应触发'),
    );
    n.start();
    addTearDown(n.stop);
    final banners = <ReplyCompletion>[];
    final sub = n.banners.listen(banners.add);
    addTearDown(sub.cancel);

    n.noteVcpChatEnd();
    await tester.pump(Duration.zero); // broadcast 流异步投递
    expect(banners.length, 1);
    expect(banners.first.platform, 'VCP');
    expect(banners.first.status, '回复完成');
    n.noteVcpChatEnd(); // 2.5s 去重窗口内 → 不重复
    await tester.pump(Duration.zero);
    expect(banners.length, 1);
  });
}

/// 只实现事件面所需的最小假适配器（其余成员抛错即表示未被测试触达）。
class _FakeAdapter extends ChangeNotifier implements AgentAdapter {
  _FakeAdapter(this.platform);

  @override
  final AgentPlatform platform;

  final _events = StreamController<AgentEvent>.broadcast();

  @override
  Stream<AgentEvent> get events => _events.stream;

  @override
  ValueListenable<AdapterStatus> get status =>
      ValueNotifier<AdapterStatus>(const AdapterStatus());

  void emit(AgentEvent e) => _events.add(e);

  // AgentAdapter.dispose 返回 Future，与 ChangeNotifier.dispose 形状不同 → 显式桥接
  @override
  Future<void> dispose() async => super.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}
