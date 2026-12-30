// 复测 #15 项 3 —— ZCode 重连回放不得触发「回复完成」提醒。
//
// 根因：ZcodeV4SessionState._emitRow 无视 snapshotReplay 标记，重连/resync
// 的整帧回放被当作真实增量发进事件流——TextDelta 把完成提醒的「10 分钟
// 活动闸门」刷成最新，随后回放的 assistantText 终态恰好过闸 → 误弹。
// 修复后：snapshot 整帧（初次订阅/重连/resync）不发文本与终态事件，
// 只有真实 deltas 触发提醒。
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/adapters/zcode_v4_state.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:zcode_client/zcode_client.dart';

Map<String, dynamic> _snapshot({required String phase, required List<Map<String, dynamic>> rows}) =>
    {
      'sessionId': 's1',
      'logEpoch': 'epoch-1',
      'seq': 1,
      'revision': 1,
      'control': {'phase': phase, 'sessionEnded': phase.startsWith('completed')},
      'config': {'provider': 'glm', 'model': 'glm-5.3', 'thought': 'high', 'mode': 'build'},
      'usage': null,
      'queue': {'items': []},
      'pendingInteractions': [],
      'backgroundWorks': [],
      'rows': {'window': rows, 'totalCount': rows.length},
    };

Map<String, dynamic> _assistantRow(int id, String text, String state) => {
      'rowId': id,
      'turnId': 't$id',
      'kind': 'assistantText',
      'text': text,
      'state': state,
      'createdAt': 1730000000000,
      'createdAtSeq': id,
    };

void main() {
  test('快照回放：已完成历史行不发 TextDelta / 终态事件（重连防误报）', () {
    final state = ZcodeV4SessionState('s1', (e) {
      fail('快照回放不应发任何事件，实际发了：$e');
    }, (_) {});
    state.applyTopicFrame(V4TopicFrame({
      'topic': 'conversation/s1',
      'subscriptionId': 'sub-1',
      'fromSeq': 0,
      'toSeq': 2,
      'payload': {
        'kind': 'snapshot',
        'snapshot': _snapshot(phase: 'completedSuccess', rows: [
          _assistantRow(1, '三天前的一条完成回复', 'complete'),
          _assistantRow(2, '三天前的另一条', 'complete'),
        ]),
      },
    }));
    // 行内容仍要进状态（UI 渲染依赖 rows），只是不发事件
    expect(state.rows.length, 2);
    expect(state.control?['phase'], 'completedSuccess');
  });

  test('快照回放：终态相位（completedSuccess/error）不发 SessionStateEvent', () {
    var events = <AgentEvent>[];
    final state = ZcodeV4SessionState('s2', events.add, (_) {});
    state.applyTopicFrame(V4TopicFrame({
      'topic': 'conversation/s2',
      'subscriptionId': 'sub-2',
      'fromSeq': 0,
      'toSeq': 0,
      'payload': {
        'kind': 'snapshot',
        'snapshot': _snapshot(phase: 'error', rows: []),
      },
    }));
    expect(events.whereType<SessionStateEvent>()
        .where((e) => e.status == SessionStatus.error), isEmpty);
  });

  test('快照回放：running 相位仍发（仅刷新活动，供后续真实终态过闸）', () {
    var events = <AgentEvent>[];
    final state = ZcodeV4SessionState('s3', events.add, (_) {});
    state.applyTopicFrame(V4TopicFrame({
      'topic': 'conversation/s3',
      'subscriptionId': 'sub-3',
      'fromSeq': 0,
      'toSeq': 0,
      'payload': {
        'kind': 'snapshot',
        'snapshot': _snapshot(phase: 'running', rows: []),
      },
    }));
    expect(
        events.whereType<SessionStateEvent>().map((e) => e.status),
        contains(SessionStatus.running));
  });

  test('真实增量：deltas 到达的终态照常发（完成提醒的数据源）', () {
    var events = <AgentEvent>[];
    final state = ZcodeV4SessionState('s4', events.add, (_) {});
    // 先回放历史（静默）
    state.applyTopicFrame(V4TopicFrame({
      'topic': 'conversation/s4',
      'subscriptionId': 'sub-4',
      'fromSeq': 0,
      'toSeq': 1,
      'payload': {
        'kind': 'snapshot',
        'snapshot': _snapshot(phase: 'running', rows: [
          _assistantRow(1, '旧回复', 'complete'),
        ]),
      },
    }));
    final replayed = events.length;
    // 真实增量：新一轮回复完成
    state.applyTopicFrame(V4TopicFrame({
      'topic': 'conversation/s4',
      'subscriptionId': 'sub-4',
      'fromSeq': 1,
      'toSeq': 3,
      'payload': {
        'kind': 'deltas',
        'deltas': [
          {'op': 'row.appended', 'row': _assistantRow(2, '刚刚完成的回复', 'complete')},
        ],
      },
    }));
    expect(events.length, greaterThan(replayed));
    expect(events.retype<TextDelta>().map((e) => e.delta), contains('刚刚完成的回复'));
    expect(
        events.retype<SessionStateEvent>().map((e) => e.status),
        contains(SessionStatus.completed));
  });
}

extension _Retype<T extends AgentEvent> on Iterable<AgentEvent> {
  Iterable<T> retype<T extends AgentEvent>() => whereType<T>();
}
