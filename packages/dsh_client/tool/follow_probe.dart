// 定向探针：打印 session/follow 与 session/page 的原始帧
// 用法: dart run tool/follow_probe.dart http://127.0.0.1:3080/?token=XXX [sessionId]
// 全程硬超时（默认 30s，防挂死），SIGINT 优雅退出。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dsh_client/dsh_client.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    print('用法: dart run tool/follow_probe.dart http://host:3080/?token=XXX [sessionId]');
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
    await _runProbe(client, launch, args.length > 1 ? args[1] : null)
        .timeout(const Duration(seconds: 30));
  } on TimeoutException {
    exitCode_ = 2;
    print('PROBE_TIMEOUT（30s 预算内未完成）');
  } catch (e) {
    exitCode_ = 1;
    print('PROBE_ERROR: $e');
  } finally {
    await client.dispose();
    await sigSub.cancel();
    if (sigint) exitCode_ = 130;
    print(switch (exitCode_) {
      0 => 'PROBE_OK',
      130 => 'PROBE_ABORTED',
      _ => 'PROBE_DONE(code=$exitCode_)',
    });
  }
  exit(exitCode_);
}

Future<void> _runProbe(
    DshClient client, DshLaunchUrl launch, String? targetSession) async {
  await client.login(launch).timeout(const Duration(seconds: 15));
  await client.connectStreams().timeout(const Duration(seconds: 10));
  await Future<void>.delayed(const Duration(seconds: 1));
  final sessions = await client.listSessions().timeout(const Duration(seconds: 15));
  if (sessions.isEmpty) {
    print('no sessions');
    return;
  }
  final target = targetSession != null
      ? sessions.firstWhere(
          (s) => s.sessionId == targetSession,
          orElse: () => sessions.first)
      : sessions.first;
  print('target: ${target.sessionId} asOfSeq=${target.asOfSeq}');

  // 1. page 原始响应
  final r = await client.rpc.call('session/page', {
    'request': {
      'address': {'kind': 'session', 'sessionId': target.sessionId},
      'throughSeq': target.asOfSeq ?? 0,
      'maxMessages': 10,
    },
  }).timeout(const Duration(seconds: 15));
  final enc = jsonEncode(r.value);
  print('PAGE ok=${r.ok} body[0..1200]: ${enc.substring(0, enc.length.clamp(0, 1200))}');

  // 2. follow 原始帧（监听 mux.frames）
  final frames = <String>[];
  final sub = client.mux.frames.listen((f) {
    final v = f.value == null ? '(no value)' : jsonEncode(f.value);
    frames.add('type=${f.type} sid=${f.streamId} value[0..400]=${v.toString().substring(0, v.toString().length.clamp(0, 400))}');
  });
  final done = client.followSession(target.sessionId).listen((_) {});
  await Future<void>.delayed(const Duration(seconds: 5));
  print('FRAMES captured: ${frames.length}');
  for (final f in frames.take(6)) { print('  $f'); }
  await sub.cancel();
  await done.cancel();
}
