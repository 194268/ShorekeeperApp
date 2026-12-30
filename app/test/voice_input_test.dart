import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shorekeeper_app/ui/voice_input.dart';

/// 复测 #16：语音输入「初始化失败」根因修复的回归测试。
///
/// 真根因 = manifest 缺 `<queries>` RecognitionService（Android 11+ 包可见性）
/// → 插件 initialize() 抛 `recognizer_not_available`。这里在方法通道层模拟
/// 插件行为，断言 SkVoice 把失败分类为**可操作提示**（权限 / 无引擎 / 其他），
/// 不再笼统报「语音初始化失败」；成功路径断言 listen 已按 SpeechListenOptions
/// 发出（locale 归一化 zh-CN→zh_CN）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ch = MethodChannel('plugin.csdcorp.com/speech_to_text');
  final calls = <String, Object?>{};

  /// 抓 SkToast 胶囊里的纯文本（Text.rich → RichText）。
  String? toastText(WidgetTester tester) {
    for (final w in tester.allWidgets.whereType<RichText>()) {
      final t = w.text.toPlainText();
      if (t.contains('麦克风') || t.contains('语音识别') || t.contains('语音初始化')) {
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

  Future<void> pumpHarness(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () =>
                  SkVoice.toggle(context, target: TextEditingController(), platform: 'DSH'),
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

  testWidgets('initialize 抛 recognizer_not_available（无识别服务）→ 分类为无引擎提示',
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
    expect(text, contains('国产 ROM'));
  });

  testWidgets('initialize 抛 missing_context → 可操作提示（重启 App）', (tester) async {
    final text = await tapAndCapture(tester, (call) async {
      if (call.method == 'initialize') {
        throw PlatformException(code: 'missing_context', message: 'ctx null');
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
}
