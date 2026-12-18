// 活体冒烟：token 登录 → session/list → mux $events ready → session/follow 首帧
// 用法: dart run tool/dsh_smoke.dart http://127.0.0.1:3080/?token=XXX [--timeout=45]
// 全程硬超时（默认 45s，防挂死），SIGINT 优雅退出（dispose 后退出码 130）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dsh_client/dsh_client.dart';

Future<void> main(List<String> args) async {
  final timeoutSec = int.tryParse(
          args.where((a) => a.startsWith('--timeout=')).toList().firstOrNull?.split('=')[1] ??
              '') ??
      45;
  if (args.isEmpty) {
    print('用法: dart run tool/dsh_smoke.dart http://host:3080/?token=XXX [--timeout=45]');
    exit(64);
  }
  final launch = DshLaunchUrl.tryParse(args.first);
  if (launch == null) { print('BAD_URL'); exit(64); }
  final client = DshClient(config: DshClientConfig(baseUrl: launch.base));
  var sigint = false;
  var exitCode_ = 0;
  final sigSub = ProcessSignal.sigint.watch().listen((_) {
    sigint = true;
    print('\nSIGINT — 优雅退出…');
  });
  try {
    await _runSmoke(client, launch)
        .timeout(Duration(seconds: timeoutSec));
  } on TimeoutException {
    exitCode_ = 2;
    print('SMOKE_TIMEOUT（${timeoutSec}s 预算内未完成）');
  } catch (e) {
    exitCode_ = 1;
    print('SMOKE_ERROR: $e');
  } finally {
    await client.dispose();
    await sigSub.cancel();
    if (sigint) exitCode_ = 130;
    print(switch (exitCode_) {
      0 => 'SMOKE_OK',
      2 => 'SMOKE_DONE(timeout)',
      130 => 'SMOKE_ABORTED',
      _ => 'SMOKE_DONE(error)',
    });
  }
  exit(exitCode_);
}

Future<void> _runSmoke(DshClient client, DshLaunchUrl launch) async {
  print('== login ==');
  await client.login(launch).timeout(const Duration(seconds: 15));
  print('cookie ok: ${client.describeCookieForDebug()}');
  await client.connectStreams().timeout(const Duration(seconds: 10));
  print('== session/list ==');
  final sessions = await client.listSessions().timeout(const Duration(seconds: 15));
  print('sessions: ${sessions.length}');
  for (final s in sessions.take(5)) {
    final t = s.title ?? '(no title)';
    print('  ${s.sessionId} running=${s.running} title=${t.substring(0, t.length.clamp(0, 40))}');
  }
  print('== mux events stream ==');
  await Future<void>.delayed(const Duration(seconds: 3));
  print('ready captured: ${client.eventReady != null} (host home: ${client.eventReady?.home})');
  if (sessions.isEmpty) return;
  final first = sessions.first;
  print('== history page of first session (asOfSeq=${first.asOfSeq}) ==');
  final turns = await client.historyPage(first.sessionId,
          throughSeq: first.asOfSeq ?? 0, maxMessages: 5)
      .timeout(const Duration(seconds: 15));
  print('history turns: ${turns.length}');
  if (turns.isNotEmpty) {
    final p = turns.last.prompt;
    print('  last prompt: ${p.substring(0, p.length.clamp(0, 50))}');
  }
  print('== follow stream (first frame or 6s quiet) ==');
  final openVal = await client.followSession(first.sessionId).first
      .timeout(const Duration(seconds: 6), onTimeout: () => '(quiet — no live turn)');
  final enc = jsonEncode(openVal);
  print('follow opening: ${enc.substring(0, enc.length.clamp(0, 400))}');
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
