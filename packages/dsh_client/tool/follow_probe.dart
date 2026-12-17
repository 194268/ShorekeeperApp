// 定向探针：打印 session/follow 与 session/page 的原始帧
import 'dart:async';
import 'dart:convert';
import 'package:dsh_client/dsh_client.dart';

Future<void> main(List<String> args) async {
  final launch = DshLaunchUrl.tryParse(args.first);
  final client = DshClient(config: DshClientConfig(baseUrl: launch!.base));
  await client.login(launch);
  await client.connectStreams();
  await Future<void>.delayed(const Duration(seconds: 1));
  final sessions = await client.listSessions();
  final target = sessions.first;
  print('target: ${target.sessionId} asOfSeq=${target.asOfSeq}');

  // 1. page 原始响应
  final r = await client.rpc.call('session/page', {
    'request': {
      'address': {'kind': 'session', 'sessionId': target.sessionId},
      'throughSeq': target.asOfSeq ?? 0,
      'maxMessages': 10,
    },
  });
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
  await client.dispose();
  print('PROBE_OK');
}
