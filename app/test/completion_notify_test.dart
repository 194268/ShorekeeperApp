import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/notify/completion_notify.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

/// 回复完成提醒（复测 #12/#13）单元测试：
/// DSH turn/end 确定性终态 + 空闲兜底（工具/思考活动重置、见过 turn/end 即停用）
/// / ZCode 终态去抖 + 订阅回放防误报 / 开关 / 前后台分流 / 横幅摘要与 sessionId。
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

    // ── 2. ZCode 活动后完成 → 1.5s 去抖后一次横幅（带 sessionId 供跳转）──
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
    expect(banners.first.sessionId, 'z1', reason: '横幅点按跳转需要 sessionId');

    // ── 3. 同会话同状态 2.5s 内重复事件 → 不重复提醒 ──
    zcode.emit(SessionStateEvent('z1',
        status: SessionStatus.completed, title: '重构任务'));
    zcode.emit(TextDelta('z1', 'again')); // 刷新活动
    await tester.pump(const Duration(milliseconds: 1600));
    expect(banners.length, 1);

    // ── 4. DSH：工具调用活动重置空闲计时（复测 #13 误报修复）──
    dsh.emit(TextDelta('d1', '这是一条 DSH 回复的正文'));
    await tester.pump(const Duration(milliseconds: 3000));
    dsh.emit(ToolCallEvent('d1',
        callId: 'c1', toolName: 'Bash', phase: ToolPhase.started));
    await tester.pump(const Duration(milliseconds: 2000));
    expect(banners.length, 1, reason: '工具执行是回合内活动，3.5s 空闲判据必须被重置');
    // 工具之后没有新文本/终态 → 兜底最终会发（3.5s 无任何活动）
    await tester.pump(const Duration(milliseconds: 2500));
    expect(banners.length, 2, reason: '兜底空闲判据仍应在彻底空闲后发一次');
    expect(banners.last.platform, 'DSH');
    expect(banners.last.snippet, contains('DSH 回复'));
    expect(banners.last.sessionId, 'd1');

    // ── 5. DSH turn/end（确定性终态）→ 去抖后提醒，且停用空闲猜测 ──
    dsh.emit(TextDelta('d2', 'turn/end 路径的回复'));
    dsh.emit(SessionStateEvent('d2', status: SessionStatus.running));
    dsh.emit(SessionStateEvent('d2', status: SessionStatus.completed));
    await tester.pump(const Duration(milliseconds: 1800));
    expect(banners.length, 3);
    expect(banners.last.platform, 'DSH');
    expect(banners.last.status, '回复完成');
    final afterTurnEnd = banners.length;
    // turn/end 已见 → 3.5s 文本空闲不再产生第二条
    dsh.emit(TextDelta('d2', 'turn/end 后的零散文本'));
    await tester.pump(const Duration(milliseconds: 4200));
    expect(banners.length, afterTurnEnd, reason: '见过 turn/end 的会话不再走空闲猜测');

    // ── 6. 总开关关闭 → 全静默 ──
    final before = banners.length;
    n.enabled = false;
    zcode.emit(TextDelta('z2', '活动'));
    zcode.emit(SessionStateEvent('z2',
        status: SessionStatus.completed, title: '被关闭的会话'));
    await tester.pump(const Duration(milliseconds: 2000));
    expect(banners.length, before);
    n.enabled = true;

    // ── 7. 后台 → 系统通知回调（而非横幅）──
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
