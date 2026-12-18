// 回归测试：WaveBackdrop 不得吞掉点击（用户实测 P0 bug——整树 IgnorePointer
// 导致登录页/首页所有按钮无响应）。背景绘制层必须 IgnorePointer，UI 层必须可点。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/theme/wave_backdrop.dart';

void main() {
  testWidgets('WaveBackdrop 内按钮可点击（回归：点击无响应 bug）', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: WaveBackdrop(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Center(
              child: FilledButton(
                onPressed: () => taps++,
                child: const Text('点我'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('点我'));
    await tester.pump();
    expect(taps, 1, reason: 'WaveBackdrop 的 child 被手势层遮挡，点击应直达按钮');
  });

  testWidgets('WaveBackdrop 内 TextField 可输入', (tester) async {
    final ctrl = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        home: WaveBackdrop(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Center(child: TextField(controller: ctrl)),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'http://host:3080/?token=x');
    expect(ctrl.text, 'http://host:3080/?token=x',
        reason: '输入框必须能接收文本（IgnorePointer 会吞掉焦点点击）');
  });
}
