// 活体冒烟：token 登录 → session/list → mux $events ready → session/follow 首帧
// 用法: dart run tool/dsh_smoke.dart http://127.0.0.1:3080/?token=XXX
import 'dart:async';
import 'dart:convert';
import 'package:dsh_client/dsh_client.dart';

Future<void> main(List<String> args) async {
  final launch = DshLaunchUrl.tryParse(args.first);
  if (launch == null) { print('BAD_URL'); return; }
  final client = DshClient(config: DshClientConfig(baseUrl: launch.base));
  print('== login ==');
  await client.login(launch);
  print('cookie ok: ${client.describeCookieForDebug()}');
  await client.connectStreams();
  print('== session/list ==');
  final sessions = await client.listSessions();
  print('sessions: ${sessions.length}');
  for (final s in sessions.take(5)) {
    print('  ${s.sessionId} running=${s.running} title=${(s.title ?? '(no title)').substring(0, (s.title ?? '(no title)').length.clamp(0, 40))}');
  }
  print('== mux events stream ==');
  await Future<void>.delayed(const Duration(seconds: 3));
  print('ready captured: ${client.eventReady != null} (host home: ${client.eventReady?.home})');
  if (sessions.isNotEmpty) {
    final first = sessions.first;
    print('== history page of first session (asOfSeq=${first.asOfSeq}) ==');
    final turns = await client.historyPage(first.sessionId,
        throughSeq: first.asOfSeq ?? 0, maxMessages: 5);
    print('history turns: ${turns.length}');
    if (turns.isNotEmpty) {
      print('  last prompt: ${turns.last.prompt.substring(0, turns.last.prompt.length.clamp(0, 50))}');
    }
    print('== follow stream (first frame or 6s quiet) ==');
    final openVal = await client.followSession(first.sessionId).first
        .timeout(const Duration(seconds: 6), onTimeout: () => '(quiet — no live turn)');
    final enc = jsonEncode(openVal);
    print('follow opening: ${enc.substring(0, enc.length.clamp(0, 400))}');
  }
  await client.dispose();
  print('SMOKE_OK');
}
