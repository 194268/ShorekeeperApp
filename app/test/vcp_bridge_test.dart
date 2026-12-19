import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/vcp/vcp_bridge_client.dart';

void main() {
  group('GlmUsage 解析（桥 /api/usage 投影）', () {
    test('windows + monthly 完整解析', () {
      final j = jsonDecode('''
      {
        "ok": true, "cached": false, "level": "pro",
        "windows": [
          {"scope": "5h", "percentage": 42.5, "nextResetTime": 1797700000000},
          {"scope": "week", "percentage": 13.0, "nextResetTime": 1798300000000}
        ],
        "monthly": {"used": 37, "limit": 100},
        "fetchedAt": 1797696000000
      }
      ''') as Map<String, dynamic>;
      final u = GlmUsage.fromJson(j);
      expect(u.level, 'pro');
      expect(u.windows.length, 2);
      expect(u.windows[0].scope, '5h');
      expect(u.windows[0].percentage, closeTo(42.5, 0.01));
      expect(u.windows[1].label, '本周');
      expect(u.monthly!.used, 37);
      expect(u.monthly!.limit, 100);
      expect(describeGlmUsage(u), contains('43%'));
    });

    test('percentage 越界钳制在 0..100', () {
      final u = GlmUsage.fromJson({
        'level': '',
        'windows': [
          {'scope': '5h', 'percentage': 120, 'nextResetTime': 0},
        ],
        'monthly': null,
        'fetchedAt': 0,
      });
      expect(u.windows.single.percentage, 100);
    });
  });

  group('VcpSseEvent', () {
    test('history 帧解析出消息列表', () {
      final e = VcpSseEvent(
          'history',
          jsonEncode({
            'topic': 'default',
            'messages': [
              {'id': 'm1', 'role': 'user', 'content': '你好'},
              {
                'id': 'm2', 'role': 'assistant', 'content': '海岸在线',
                'timestamp': 1797696000000,
              },
            ],
          }));
      final j = e.json!;
      expect(j['messages'], hasLength(2));
      final m = VcpMessage.fromJson(j['messages'][1] as Map<String, dynamic>);
      expect(m.isAssistant, isTrue);
      expect(m.timestamp, isNotNull);
    });

    test('非 JSON data 不崩溃', () {
      expect(const VcpSseEvent('chat-end', 'not json').json, isNull);
    });
  });
}
