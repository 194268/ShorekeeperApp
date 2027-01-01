import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shorekeeper_app/ui/voice_input.dart';

/// 复测 #16/#17：语音输入「初始化失败」根因修复的回归测试。
///
/// #17 补全真根因链（插件源码级）：插件抛出的错误码是 **camelCase 枚举 name**
/// （`recognizerNotAvailable`）——#16 按蛇形匹配永远落空；且该错误 = 设备上
/// 没有任何 RecognitionService 引擎。断言：
/// - 两种拼法都分类为「无引擎」，无后备时给出 DSH 指引；
/// - 有后备（DSH 已连接注入）时自动切录音路径，停录后经 remoteStt 回填；
/// - 权限拒绝 / 成功路径维持 #16 行为。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ch = MethodChannel('plugin.csdcorp.com/speech_to_text');
  final calls = <String, Object?>{};

  /// 抓 SkToast 胶囊里的纯文本（Text.rich → RichText）。
  String? toastText(WidgetTester tester) {
    for (final w in tester.allWidgets.whereType<RichText>()) {
      final t = w.text.toPlainText();
      if (t.contains('麦克风') ||
          t.contains('语音识别') ||
          t.contains('语音初始化') ||
          t.contains('没有听清')) {
        return t;
      }
    }
    return null;
  }

  /// 冲掉 SkToast 的收起 Timer（2.6s 自动收起 + 200ms 摘除）——
  /// widget 测试结束时不允许残留 pending Timer。
  Future<void> flushToastTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 250));
  }

  TextEditingController? _lastTarget;

  Future<void> pumpHarness(WidgetTester tester) async {
    _lastTarget = TextEditingController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => SkVoice.toggle(context,
                  target: _lastTarget!, platform: 'DSH'),
              child: const Text('mic'),
            ),
          ),
        ),
      ),
    ));
  }

  /// 失败路径共通流程：mock → 点按 → 断言提示文本。
  Future<String?> tapAndCapture(WidgetTester tester,
      Future<Object?> Function(MethodCall call) handler) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, handler);
    await pumpHarness(tester);
    await tester.tap(find.text('mic'));
    await tester.pumpAndSettle();
    final text = toastText(tester);
    await flushToastTimers(tester);
    return text;
  }

  setUp(() {
    calls.clear();
    _lastTarget?.dispose();
    _lastTarget = null;
    // 静态注入复位（跨测试隔离）。
    SkVoice.recorderFactory = null;
    SkVoice.remoteStt = null;
    SkVoice.remoteSttAvailable = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      calls[call.method] = call.arguments;
      switch (call.method) {
        case 'initialize':
          return true;
        case 'has_permission':
          return true;
        case 'locales':
          return <dynamic>['en_US', 'zh-CN'];
        case 'system_locale':
          return 'zh-CN';
        default:
          return null;
      }
    });
  });

  test('classifyInitCode：camelCase 与 snake_case 等价（#17 教训锚点）', () {
    expect(SkVoice.classifyInitCode('recognizerNotAvailable'),
        SkInitFailure.noRecognizer);
    expect(SkVoice.classifyInitCode('recognizer_not_available'),
        SkInitFailure.noRecognizer);
    expect(
        SkVoice.classifyInitCode('missingContext'), SkInitFailure.missingContext);
    expect(SkVoice.classifyInitCode('missing_context'),
        SkInitFailure.missingContext);
    expect(SkVoice.classifyInitCode('error_permission_denied'),
        SkInitFailure.permission);
    expect(SkVoice.classifyInitCode('whatever'), SkInitFailure.unknown);
  });

  testWidgets('initialize 返回 false（权限弹窗被拒/永久拒绝）→ 分类为权限提示',
      (tester) async {
    final text = await tapAndCapture(tester, (call) async {
      if (call.method == 'initialize') return false;
      return null;
    });
    expect(text, isNotNull);
    expect(text, contains('麦克风权限未授予'));
    expect(text, contains('点按本提示打开系统设置'));
  });

  testWidgets('initialize 抛 recognizer_not_available（无识别服务、无后备）→ DSH 指引',
      (tester) async {
    final text = await tapAndCapture(tester, (call) async {
      if (call.method == 'initialize') {
        throw PlatformException(
          code: 'recognizer_not_available',
          message: 'Speech recognition not available on this device',
        );
      }
      return null;
    });
    expect(text, isNotNull);
    expect(text, contains('本机没有可用的语音识别服务'));
    expect(text, contains('DSH 未连接'));
    expect(text, contains('SenseVoice'));
  });

  testWidgets('camelCase recognizerNotAvailable 同样分类为无引擎（#16 落空修复）',
      (tester) async {
    final text = await tapAndCapture(tester, (call) async {
      if (call.method == 'initialize') {
        throw PlatformException(
          code: 'recognizerNotAvailable',
          message: 'Speech recognition not available on this device',
        );
      }
      return null;
    });
    expect(text, isNotNull);
    expect(text, contains('本机没有可用的语音识别服务'));
  });

  testWidgets('无引擎 + 后备可用 → 自动切录音路径：停录后 remoteStt 回填输入框',
      (tester) async {
    var permissionAsked = false;
    SkVoice.remoteSttAvailable = () => true;
    SkVoice.remoteStt = (Uint8List wav) async {
      expect(wav.length, greaterThan(44), reason: '应把录音 WAV 字节交给引擎识别');
      return '  引擎听写结果  ';
    };
    SkVoice.recorderFactory = () {
      return _FakeRecorder(
        onEnsurePermission: () => permissionAsked = true,
        onStop: () => Uint8List.fromList(List.filled(64, 7)),
      );
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      if (call.method == 'initialize') {
        throw PlatformException(
            code: 'recognizerNotAvailable', message: 'no engine');
      }
      return null;
    });
    await pumpHarness(tester);
    // 第一次点按：落到录音路径。
    await tester.tap(find.text('mic'));
    await tester.pumpAndSettle();
    expect(permissionAsked, isTrue);
    expect(SkVoice.isListening, isTrue, reason: '录音中（含远程路径）应呈现听写态');
    // 第二次点按：停止 + 转写 + 回填。
    await tester.tap(find.text('mic'));
    await tester.pumpAndSettle();
    expect(SkVoice.isListening, isFalse);
    expect(_lastTarget!.text, '引擎听写结果',
        reason: '识别文本应去首尾空白后填输入框（不自动发送）');
    await flushToastTimers(tester);
  });

  testWidgets('录音权限被拒 → 麦克风提示（点按直达设置）', (tester) async {
    SkVoice.remoteSttAvailable = () => true;
    SkVoice.remoteStt = (Uint8List wav) async => '不该被调用';
    SkVoice.recorderFactory = () => _FakeRecorder(onEnsurePermission: () => false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      if (call.method == 'initialize') {
        throw PlatformException(
            code: 'recognizerNotAvailable', message: 'no engine');
      }
      return null;
    });
    final text = await tapAndCapture(tester, (call) async => null);
    expect(text, isNotNull);
    expect(text, contains('麦克风权限未授予'));
  });

  testWidgets('initialize 抛 missing_context → 可操作提示（重启 App）', (tester) async {
    final text = await tapAndCapture(tester, (call) async {
      if (call.method == 'initialize') {
        throw PlatformException(code: 'missingContext', message: 'ctx null');
      }
      return null;
    });
    expect(text, isNotNull);
    expect(text, contains('重启 App'));
  });

  testWidgets('成功路径：listen 以 SpeechListenOptions 发出（locale 归一化 zh-CN→zh_CN）',
      (tester) async {
    await pumpHarness(tester);
    await tester.tap(find.text('mic'));
    await tester.pump();
    expect(calls.containsKey('listen'), isTrue,
        reason: 'initialize 成功后必须发出 listen');
    final opts = calls['listen'] as Map<Object?, Object?>;
    expect(opts['localeId'], 'zh_CN',
        reason: '设备上报 zh-CN 也应归一化为 zh_CN');
    expect(opts['partialResults'], isTrue);
    await flushToastTimers(tester);
  });

    // #18 真根因：SkWavRecorderImpl 上一轮已实现但从未接线——生产环境
    // factory 恒为 null，真机永远弹「语音后备不可用（本机录音组件缺失）」。
    // 现取值处默认回落到插件实现（测试仍可注入假体）。
    test('#18 项 1：recorderFactory 未注入时默认回落插件实现', () {
      SkVoice.recorderFactory = null;
      expect(SkVoice.effectiveRecorderFactory(), isA<SkWavRecorderImpl>());
    });
}

/// 录音器假体（权限可控 / 停录返回预置 WAV）。
class _FakeRecorder implements SkWavRecorder {
  _FakeRecorder({required this.onEnsurePermission, this.onStop});

  final bool Function() onEnsurePermission;
  final Uint8List Function()? onStop;

  @override
  Future<bool> ensurePermission() async => onEnsurePermission();

  @override
  Future<void> start() async {}

  @override
  Future<Uint8List?> stop() async => onStop?.call();

  @override
  Future<void> cancel() async {}
}
