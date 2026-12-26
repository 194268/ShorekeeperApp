// 真桌面端全链路活体探针（复测 #12：连接后读不到会话 / 切出重连）。
//
// 复用生产 ZcodeAdapter（真 socket + 真 token 流程）直连桌面远控，
// 打印 linkSteps / 状态 / 会话行数 / 通道诊断日志，定位链路断点。
//
// 硬超时 + KICKED 记录跳过；凭据只从 need/ 运行时读取，绝不打印。
// 默认跳过：SHOREKEEPER_LIVE_PROBE=1 flutter test 才会真正执行。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:zcode_client/zcode_client.dart';

import 'package:shorekeeper_app/adapters/zcode_adapter.dart';

class _Log implements AdapterLog {
  @override
  void line(String scope, String message) => print('[zcode] $message');
}

Future<void> main() async {
  if (Platform.environment['SHOREKEEPER_LIVE_PROBE'] != '1') {
    return; // 常规测试跑跳过（无网络、无凭据依赖）
  }
  final needDir = r'D:\VCP\ShorekeeperApp\need';
  final jwtRaw = File('$needDir\\可用的zcodejwtwoken.txt').readAsStringSync();
  final jwt = RegExp(r'Bearer\s+([A-Za-z0-9._-]+)').firstMatch(jwtRaw)?.group(1);
  final pairRaw = File('$needDir\\zcodeurl.txt').readAsStringSync().trim();
  final pairUrl = Uri.tryParse(pairRaw);
  print('jwt=${jwt == null ? 'MISSING' : 'ok(${jwt.length})'} pair=${pairUrl != null}');
  if (jwt == null || pairUrl == null) return;

  final adapter = ZcodeAdapter(
    tokenProvider: StaticJwtTokenProvider(jwt),
  );
  await adapter.init(InMemoryVault(), _Log());

  // 状态跟踪
  adapter.status.addListener(() {
    final s = adapter.status.value;
    print('■ status: auth=${s.auth.name} link=${s.link.name} detail=${s.detail}');
  });

  // 总预算 100s（含订阅/重试窗口）；硬超时由 flutter test --timeout 兜底
  final budget = Timer(const Duration(seconds: 100), () {
    print('PROBE_TIMEOUT');
  });

  final r = await adapter.loginFromUrl(pairUrl);
  print('loginFromUrl ok=${r.ok} error=${r.error}');
  if (!r.ok) {
    budget.cancel();
    await adapter.dispose();
    return;
  }

  // 等引导链走完（最多 70s，每 5s 打一次进度）
  for (var i = 0; i < 14; i++) {
    await Future<void>.delayed(const Duration(seconds: 5));
    final sessions = await adapter.listSessions();
    print(
        '── t=${(i + 1) * 5}s phase=${adapter.linkPhase} '
        'sessions=${sessions.length} rows=${adapter.sessionRowCount} '
        'offPeak=${adapter.offPeakTasks.length}');
    for (final st in adapter.linkSteps) {
      print('   step ${st.name}:${st.state.name} ${st.detail}');
    }
    if (adapter.linkPhase == 'ready' && sessions.isNotEmpty) break;
    if (adapter.linkPhase == 'failed') break;
  }

  final sessions = await adapter.listSessions();
  print('══ FINAL: phase=${adapter.linkPhase} sessions=${sessions.length}');
  for (final s in sessions.take(10)) {
    print('   · ${s.title} [${s.status.name}] running=${s.running}');
  }
  if (sessions.isNotEmpty) {
    // 验证会话打开（订阅 conversation/<id>）与历史行
    final id = sessions.first.sessionId;
    await adapter.openSession(id);
    await Future<void>.delayed(const Duration(seconds: 6));
    final rows = await adapter.history(id);
    print('══ openSession($id) rows=${rows.length}');
    for (final row in rows.take(6)) {
      print('   row ${row.role}: ${row.text.length.clamp(0, 80)} chars');
    }
    // 通道服务面探活：模型目录 / 额度 / 定时 / 统计（每个独立 try）
    final catalog = await adapter.modelCatalog();
    print('══ modelCatalog=${catalog?.length ?? 'null'}');
    final ent = await adapter.usageEntitlement();
    print('══ entitlement=${ent?.keys.toList()}');
    final (autos, autoErr) = await adapter.listAutomationsE();
    print('══ automations=${autos?.length ?? 'null'} err=$autoErr');
    final (stats, statErr) = await adapter.usageStatsE();
    print('══ usageStats=${stats?.keys.toList()} err=$statErr');
  }
  print('══ relayState=${adapter.relayStateName}');
  print('══ debug tail:');
  for (final l in adapter.debugLog().toList().takeLast(40)) {
    print('   $l');
  }

  budget.cancel();
  await adapter.disconnect();
  await adapter.dispose();
}

extension _TakeLast<T> on List<T> {
  Iterable<T> takeLast(int n) =>
      length <= n ? this : sublist(length - n);
}
