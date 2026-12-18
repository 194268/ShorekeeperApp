// 守听服务迁移测试：桥 URL 派生（legacy :7777/api/events 的可配置化）与事件投影
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/guard/guard_controller.dart';

void main() {
  group('GuardController.deriveBridgeUrl', () {
    test('DSH URL 同主机派生 :7777/api/events（legacy 硬编码的可配置化）', () {
      expect(
        GuardController.deriveBridgeUrl('http://100.102.28.66:3080'),
        'http://100.102.28.66:7777/api/events',
      );
    });

    test('带 token 参数与尾斜线的 DSH URL 也正确派生', () {
      expect(
        GuardController.deriveBridgeUrl('http://10.1.2.3:3080/?token=abc'),
        'http://10.1.2.3:7777/api/events',
      );
    });

    test('覆盖值优先于自动派生', () {
      expect(
        GuardController.deriveBridgeUrl('http://10.1.2.3:3080',
            override: 'http://192.168.1.5:8888/api/events'),
        'http://192.168.1.5:8888/api/events',
      );
    });

    test('空白覆盖值视为未覆盖', () {
      expect(
        GuardController.deriveBridgeUrl('http://10.1.2.3:3080', override: '  '),
        'http://10.1.2.3:7777/api/events',
      );
    });

    test('非法/空输入返回 null', () {
      expect(GuardController.deriveBridgeUrl(null), isNull);
      expect(GuardController.deriveBridgeUrl(''), isNull);
      expect(GuardController.deriveBridgeUrl('not a url'), isNull);
    });
  });

  group('GuardEvent', () {
    test('map 投影：chat-end 带 cancelled 标志', () {
      final e = GuardEvent.fromMap({'type': 'chat-end', 'cancelled': true});
      expect(e.type, 'chat-end');
      expect(e.cancelled, isTrue);
    });

    test('online/offline 投影', () {
      expect(GuardEvent.fromMap({'type': 'online'}).type, 'online');
      expect(GuardEvent.fromMap({'type': 'offline'}).type, 'offline');
    });

    test('畸形载荷安全降级为 unknown（协议纪律：不崩溃）', () {
      expect(GuardEvent.fromMap(null).type, 'unknown');
      expect(GuardEvent.fromMap(42).type, 'unknown');
    });
  });
}
