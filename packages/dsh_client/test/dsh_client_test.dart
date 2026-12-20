import 'package:dsh_client/dsh_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('DshLaunchUrl', () {
    test('解析标准启动 URL', () {
      final u = DshLaunchUrl.tryParse('http://127.0.0.1:3080/?token=abc123');
      expect(u, isNotNull);
      expect(u!.token, 'abc123');
      // Uri(path:'/') 的规范形式带尾斜杠，且不再有尾随 '?'
      expect(u.base.toString(), 'http://127.0.0.1:3080/');
      expect(u.base.toString(), isNot(contains('?')));
      expect(u.authority, '127.0.0.1:3080');
      expect(u.loginUri.toString(), contains('token=abc123'));
    });

    test('网关地址（dshgo）：裸 URL 无 token 合法', () {
      final u = DshLaunchUrl.tryParse('http://100.102.28.66:3081');
      expect(u, isNotNull);
      expect(u!.hasToken, isFalse);
      expect(u.baseUrlString, 'http://100.102.28.66:3081');
      expect(u.loginUri.toString(), 'http://100.102.28.66:3081/');
      expect(u.loginUri.toString(), isNot(contains('?')));
      expect(u.authority, '100.102.28.66:3081');
    });

    test('网关地址：尾斜杠/空格/漏 scheme 容错', () {
      expect(DshLaunchUrl.tryParse('  http://100.102.28.66:3081/  ')!.baseUrlString,
          'http://100.102.28.66:3081');
      expect(DshLaunchUrl.tryParse('100.102.28.66:3081')!.baseUrlString,
          'http://100.102.28.66:3081');
      expect(DshLaunchUrl.tryParse(''), isNull);
    });

    test('旧 token 形态归一化：base 剥离 token（迁移期）', () {
      final u = DshLaunchUrl.tryParse('http://100.102.28.66:3081/?token=abc');
      expect(u!.hasToken, isTrue);
      expect(u.baseUrlString, 'http://100.102.28.66:3081');
    });

    test('拒绝非 http scheme', () {
      expect(DshLaunchUrl.tryParse('ftp://host/?token=x'), isNull);
    });

    test('拒绝无 host', () {
      expect(DshLaunchUrl.tryParse('http://?token=x'), isNull);
    });
  });

  group('网关自动登录（dshgo）', () {
    test('裸地址根请求：Accept 含 text/html、不跟随重定向、捕获 cookie', () async {
      final client = MockClient((req) async {
        expect(req.url.toString(), 'http://100.102.28.66:3081/');
        expect(req.followRedirects, isFalse);
        expect(req.headers['accept'], contains('text/html'));
        return http.Response('', 303, headers: {
          'set-cookie':
              'dsh-auth-abc=v1.eyJh.sig; Max-Age=2592000; Path=/; HttpOnly',
          'location': 'http://100.102.28.66:3081/',
        });
      });
      final s = await loginWithToken(
          DshLaunchUrl.tryParse('http://100.102.28.66:3081')!,
          client: client,
          onReject: () async {});
      expect(s.cookieName, 'dsh-auth-abc');
      expect(s.cookieValue, 'v1.eyJh.sig');
      expect(s.headerValue, 'dsh-auth-abc=v1.eyJh.sig');
    });

    test('裸地址 401 = 该地址无网关自动鉴权', () async {
      var rejected = false;
      final client = MockClient((req) async => http.Response('', 401));
      await expectLater(
        loginWithToken(DshLaunchUrl.tryParse('http://10.0.0.5:3080')!,
            client: client, onReject: () async => rejected = true),
        throwsA(isA<DshAuthException>()
            .having((e) => e.statusCode, 'status', 401)
            .having((e) => e.message, 'msg', contains('gateway'))),
      );
      expect(rejected, isTrue);
    });
  });

  group('DshSessionRow', () {
    test('从活体验证的字段投影', () {
      final row = DshSessionRow({
        'sessionId': 'session-abc',
        'updatedAt': 1797428621044,
        'running': false,
        'blank': false,
        'agentAvailable': true,
        'cwd': 'D:\\VCP\\DSH\\boss5',
        'projections': {
          'kind': 'cached',
          'asOfSeq': 19064,
          'values': {'title': 'Boss直聘海投侦查与方案制定 (1)'},
        },
      });
      expect(row.sessionId, 'session-abc');
      expect(row.running, isFalse);
      expect(row.title, 'Boss直聘海投侦查与方案制定 (1)');
      expect(row.asOfSeq, 19064);
      expect(row.updatedAt, isNotNull);
    });

    test('标题回退到 goal.objective', () {
      final row = DshSessionRow({
        'sessionId': 's',
        'projections': {
          'values': {
            'goal': {
              'goal': {'objective': '目标文本'},
            },
          },
        },
      });
      expect(row.title, '目标文本');
    });

    test('listFromValue 过滤非 map', () {
      final rows = DshSessionRow.listFromValue({
        'items': [
          {'sessionId': 'a'},
          'junk',
          42,
        ],
      });
      expect(rows.length, 1);
      expect(rows.first.sessionId, 'a');
    });
  });

  group('DshEventFrame', () {
    test('waterfall 帧解析', () {
      final f = DshEventFrame({
        'type': 'waterfall',
        'event': 'approval/request',
        'eventId': 'ev-1',
        'agentId': 'ag-1',
        'request': {'call': {'name': 'pwsh'}},
      });
      expect(f.type, 'waterfall');
      expect(f.event, 'approval/request');
      expect(f.eventId, 'ev-1');
    });

    test('ready 帧解析', () {
      final r = DshEventReady({
        'type': 'ready',
        'clientId': 'cli-1',
        'host': {'home': 'C:\\Users\\syc'},
      });
      expect(r.clientId, 'cli-1');
      expect(r.home, 'C:\\Users\\syc');
    });
  });
}
