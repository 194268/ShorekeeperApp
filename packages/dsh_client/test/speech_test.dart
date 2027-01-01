import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// speech/*（复测 #17 项 1）：断言信封与参数形状逐键一致 typert
/// （@deepseek-ai/dsh-experimental-api-speech-to-text），编排逻辑可测。
Map<String, dynamic> captured = {};

MockClient speechClient(Object? Function(String method) replyFor) =>
    MockClient((req) async {
      captured = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
      return http.Response.bytes(
        utf8.encode(jsonEncode({
          'type': 'server-response',
          'rpcId': captured['rpcId'],
          'result': {'ok': true, 'value': replyFor(captured['method'] as String)},
        })),
        200,
      );
    });

DshClient mk(http.Client c) => DshClient(
      config: DshClientConfig(baseUrl: Uri.parse('http://100.102.28.66:3081')),
      httpClient: c,
    );

Map<String, dynamic> argsOf(String method) {
  expect(captured['type'], 'client-request');
  expect(captured['method'], method);
  return (captured['payload'] as Map<String, dynamic>)['args'] as Map<String, dynamic>;
}

Map<String, Object?> providerEntry(String phase, {String? message}) => {
      'id': 'sensevoice',
      'name': 'SenseVoice（本机）',
      'location': 'host-local',
      'languages': ['zh', 'en', 'auto'],
      'preparation': {
        'phase': phase,
        if (message != null) 'message': message,
      },
    };

Map<String, Object?> catalog(String phase, {String? message}) => {
      'maxAudioBytes': 1920000,
      'maxDurationSeconds': 60,
      'providers': [providerEntry(phase, message: message)],
      'selection': {'providerId': 'sensevoice', 'language': 'zh'},
    };

void main() {
  group('DshSpeechApi · speech/* 参数形状（typert 源码级）', () {
    test('speech/catalog 无参；投影 selection/providers/limits/下载进度', () async {
      final c = mk(speechClient((m) => {
            'maxAudioBytes': 1920000,
            'maxDurationSeconds': 60,
            'providers': [
              catalog('ready'),
              {
                'id': 'cloud-x',
                'name': '云端',
                'location': 'cloud',
                'languages': ['auto'],
                'preparation': {
                  'phase': 'downloading',
                  'resource': 'model.onnx',
                  'completedBytes': 25,
                  'totalBytes': 100,
                },
              },
            ],
            'selection': {'providerId': 'sensevoice', 'language': 'zh'},
          }));
      final cat = await c.speechCatalog();
      expect(argsOf('speech/catalog'), isEmpty);
      expect(cat['maxAudioBytes'], 1920000);
      expect((cat['selection'] as Map)['providerId'], 'sensevoice');
    });

    test('speechPrepare = providerId + options（键恒在，downloadSource 可缺）', () async {
      final c = mk(speechClient((m) => null));
      await c.speechPrepare('sensevoice');
      expect(argsOf('speech/prepare'),
          {'providerId': 'sensevoice', 'options': <String, dynamic>{}});
      await c.speechPrepare('sensevoice', downloadSource: 'modelscope.cn');
      expect(argsOf('speech/prepare')['options'], {'downloadSource': 'modelscope.cn'});
    });

    test('speechCancelPreparation = providerId', () async {
      final c = mk(speechClient((m) => null));
      await c.speechCancelPreparation('sensevoice');
      expect(argsOf('speech/cancelPreparation'), {'providerId': 'sensevoice'});
    });

    test('speechTranscribe = request{audioBase64, providerId, language} → 投影', () async {
      final c = mk(speechClient((m) => m == 'speech/transcribe'
          ? {'text': '你好守岸人', 'audioSeconds': 1.5, 'inferenceSeconds': 0.2}
          : null));
      final r = await c.speechTranscribe(
        Uint8List.fromList([1, 2, 3]),
        providerId: 'sensevoice',
        language: 'zh',
      );
      expect(r['text'], '你好守岸人');
      expect(argsOf('speech/transcribe')['request'], {
        'audioBase64': base64Encode([1, 2, 3]),
        'providerId': 'sensevoice',
        'language': 'zh',
      });
    });

    test('DshSpeechCatalog 投影：ready/downloading/failed 与下载百分比', () {
      final cat = DshSpeechCatalog.fromMap({
        'maxAudioBytes': 1920000,
        'maxDurationSeconds': 60,
        'providers': [
          providerEntry('ready'),
          {
            'id': 'cloud-x',
            'name': '云端',
            'location': 'cloud',
            'languages': ['auto'],
            'preparation': {
              'phase': 'downloading',
              'resource': 'model.onnx',
              'completedBytes': 25,
              'totalBytes': 100,
            },
          },
          providerEntry('failed', message: 'download broken'),
        ],
        'selection': {'providerId': 'sensevoice', 'language': 'zh'},
      });
      expect(cat.maxAudioBytes, 1920000);
      expect(cat.selectionProviderId, 'sensevoice');
      expect(cat.selectionLanguage, 'zh');
      expect(cat.providers.length, 3);
      expect(cat.providers[0].ready, isTrue);
      expect(cat.providers[1].downloadPercent, 25);
      expect(cat.providers[2].failed, isTrue);
      expect(cat.providers[2].failedMessage, 'download broken');
      expect(cat.providerOf('cloud-x')!.downloadPercent, 25);
      expect(cat.providerOf('nope'), isNull);
    });

    test('编排 speechDictate：ready → 直接 transcribe（不发 prepare）', () async {
      final methods = <String>[];
      final c = mk(speechClient((m) {
        methods.add(m);
        return m == 'speech/transcribe'
            ? {'text': '识别结果', 'audioSeconds': 1, 'inferenceSeconds': 0.1}
            : catalog('ready');
      }));
      final text = await c.speechDictate(Uint8List.fromList([9]), delay: (_) async {});
      expect(text, '识别结果');
      expect(methods, ['speech/catalog', 'speech/transcribe']);
    });

    test('编排 speechDictate：unprepared → prepare → 轮询到 ready → transcribe', () async {
      final phases = ['unprepared', 'downloading', 'ready'];
      var catalogCount = -1;
      final methods = <String>[];
      final c = mk(speechClient((m) {
        methods.add(m);
        if (m == 'speech/catalog') {
          catalogCount++;
          return catalog(
              catalogCount < phases.length ? phases[catalogCount] : 'ready');
        }
        if (m == 'speech/transcribe') {
          return {'text': '晚成', 'audioSeconds': 1, 'inferenceSeconds': 0.1};
        }
        return null;
      }));
      final text = await c.speechDictate(Uint8List.fromList([9]), delay: (_) async {});
      expect(text, '晚成');
      expect(methods, [
        'speech/catalog',
        'speech/prepare',
        'speech/catalog',
        'speech/catalog',
        'speech/transcribe',
      ]);
    });

    test('编排 speechDictate：failed 态直接抛 speech_prepare_failed（透传引擎 message）', () async {
      final c = mk(speechClient((m) =>
          m == 'speech/catalog' ? catalog('failed', message: 'download broken') : null));
      await expectLater(
        c.speechDictate(Uint8List.fromList([9]), delay: (_) async {}),
        throwsA(isA<DshRpcException>()
            .having((e) => e.code, 'code', 'speech_prepare_failed')
            .having((e) => e.message, 'message', contains('download broken'))),
      );
    });

    test('编排 speechDictate：超过 maxAudioBytes 拒发 transcribe', () async {
      final c = mk(speechClient((m) => m == 'speech/catalog'
          ? {
              'maxAudioBytes': 4,
              'maxDurationSeconds': 60,
              'providers': [
                {
                  'id': 'p1',
                  'name': 'P1',
                  'location': 'host-local',
                  'languages': ['zh'],
                  'preparation': {'phase': 'ready'},
                }
              ],
              'selection': {'providerId': 'p1', 'language': 'zh'},
            }
          : null));
      await expectLater(
        c.speechDictate(Uint8List.fromList([1, 2, 3, 4, 5]), delay: (_) async {}),
        throwsA(isA<DshRpcException>().having((e) => e.code, 'code', 'speech_too_large')),
      );
    });

    test('编排 speechDictate：catalog 无 provider 抛 speech_no_provider', () async {
      final c = mk(speechClient((m) => m == 'speech/catalog'
          ? {
              'maxAudioBytes': 0,
              'maxDurationSeconds': 0,
              'providers': [],
              'selection': null,
            }
          : null));
      await expectLater(
        c.speechDictate(Uint8List.fromList([9]), delay: (_) async {}),
        throwsA(isA<DshRpcException>().having((e) => e.code, 'code', 'speech_no_provider')),
      );
    });
  });


  group('#18 项 1 · 引擎未装语音插件 → 精确错误', () {
    test('speech/catalog 404 → speech_face_missing（voice-input bundle 未安装）', () async {
      final c = mk(MockClient((req) async {
        captured = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        return http.Response('not found', 404);
      }));
      await expectLater(
        c.speechDictate(Uint8List.fromList(List.filled(64, 0))),
        throwsA(isA<DshRpcException>()
            .having((e) => e.code, 'code', 'speech_face_missing')
            .having((e) => e.message, 'message', contains('voice-input-bundle'))),
      );
    });

    test('speech/catalog 其他传输错误原样透传（不误报缺插件）', () async {
      final c = mk(MockClient((req) async {
        captured = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        return http.Response('boom', 500);
      }));
      await expectLater(
        c.speechDictate(Uint8List.fromList(List.filled(64, 0))),
        throwsA(isA<DshRpcException>()
            .having((e) => e.code, 'code', 'transport')
            .having((e) => e.message, 'message', isNot(contains('voice-input')))),
      );
    });
  });
}
