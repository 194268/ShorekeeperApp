// 复测 #13 修复回归：VCP 图片（markdown 空格 URL 退化 / 桥代理）、
// ZCode 通道 scope 的 remoteSessionId 贯穿、闲时生命周期解析兜底。
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/ui/platform/vcp_shell.dart';
import 'package:shorekeeper_app/vcp/vcp_bridge_client.dart';
import 'package:zcode_client/zcode_client.dart';

void main() {
  group('VCP 图片（复测 #12 #7）', () {
    test('模型输出的 markdown 图片 URL 含裸空格 → 编码后仍识别为图片语法', () {
      const raw = '好的，这是表情包\n'
          '![图片](http://localhost:6005/pw=Images_aBcDeFgHiJk/images/守岸人表情包/0106_期待 1.webp)\n'
          '请查收';
      final out = VcpMessageBody.preprocessHtmlForTest(raw);
      expect(out.contains('![图片]('), isTrue, reason: '必须仍保留图片语法');
      expect(out.contains(RegExp(r'\]\([^)]*\s[^)]*\)')), isFalse,
          reason: '目的地不允许残留裸空白（那是退化为纯文本的根因）');
      expect(out.contains('%20'), isTrue, reason: '空格应被编码为 %20');
      expect(out.contains('守岸人表情包'), isFalse,
          reason: '非 ASCII 应被百分号编码（活体实测编码形态可拉取）');
    });

    test('无空格的 URL 原样保留（不重复编码）', () {
      const raw = '![图](http://localhost:6005/pw=x/images/a.webp)';
      final out = VcpMessageBody.preprocessHtmlForTest(raw);
      expect(out, contains('![图](http://localhost:6005/pw=x/images/a.webp)'));
    });

    test('<img> 标签仍转 markdown 图片（复测 #5 回归）', () {
      const raw = '看这个 <img src="http://localhost:6005/pw=x/a b.webp"> 好玩';
      final out = VcpMessageBody.preprocessHtmlForTest(raw);
      expect(out.contains('<img'), isFalse);
      expect(out.contains('![图片]('), isTrue);
      expect(out.contains('%20'), isTrue);
    });

    test('localhost:6005 → 桥 /img 代理（活体实测 200 webp）', () {
      final body = VcpMessageBody(
        content: '',
        isUser: false,
        bridge: VcpBridgeClient(
            baseUrlProvider: () => 'http://100.102.28.66:7777'),
      );
      final u = body.proxyForForTest(
          'http://localhost:6005/pw=Images_aBcDeFgHiJk/images/守岸人表情包/0106_期待%201.webp');
      expect(u, isNotNull);
      expect(u!.host, '100.102.28.66');
      expect(u.port, 7777);
      expect(u.path, '/img');
      expect(u.queryParameters['path'], isNotNull);
    });

    test('file:// → 桥 /file 代理', () {
      final body = VcpMessageBody(
        content: '',
        isUser: false,
        bridge: VcpBridgeClient(
            baseUrlProvider: () => 'http://100.102.28.66:7777'),
      );
      final u = body.proxyForForTest(r'file://D:\VCP\pics\a.png');
      expect(u, isNotNull);
      expect(u!.path, '/file');
      expect(u.queryParameters['path'], contains('file://'));
    });
  });

  group('ZCode 通道 scope（复测 #12 #3）', () {
    test('remoteSessionId 必须贯穿 scope（远程工作区运行时定位依据）', () {
      final scope = v4Scope({
        'workspacePath': r'D:\VCP\ShorekeeperApp',
        'workspaceIdentity': 'ident-1',
        'remoteSessionId': 'rs-9',
      });
      expect(scope['workspaceIdentity'], 'ident-1');
      expect(scope['workspacePath'], r'D:\VCP\ShorekeeperApp');
      expect(scope['remoteSessionId'], 'rs-9',
          reason: '桌面 getExistingClient 按 identity+remoteSessionId 找运行时');
    });

    test('无 identity 时用 path；无 remoteSessionId 不造键', () {
      final scope = v4Scope({'workspacePath': 'C:\\work\\proj'});
      expect(scope['workspaceIdentity'], isNull);
      expect(scope['workspacePath'], 'C:\\work\\proj');
      expect(scope.containsKey('remoteSessionId'), isFalse);
    });

    test('sessions-index topic = identity ?? path', () {
      expect(sessionsIndexTopic({'workspaceIdentity': 'i1'}), 'sessions-index/i1');
      expect(sessionsIndexTopic({'workspacePath': 'C:\\w'}), 'sessions-index/C:\\w');
    });
  });
}
