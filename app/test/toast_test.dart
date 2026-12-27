// 复测 #14 项 1：统一平台标注轻提示（SkToast）回归
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shorekeeper_app/ui/toast.dart';

void main() {
  testWidgets('SkToast：平台标注格式「ZCode：通道不可用」+ 点按回调 + 自动替换', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          return Column(children: [
            TextButton(
              onPressed: () => SkToast.show(context,
                  platform: 'ZCode', message: '通道不可用',
                  error: true, onTap: () => taps++),
              child: const Text('show1'),
            ),
            TextButton(
              onPressed: () => SkToast.show(context, message: '第二条'),
              child: const Text('show2'),
            ),
          ]);
        }),
      ),
    ));

    await tester.tap(find.text('show1'));
    await tester.pumpAndSettle();
    // 平台前缀 + 消息在同一 Text.rich 里
    expect(find.textContaining('ZCode：'), findsOneWidget);
    expect(find.textContaining('通道不可用'), findsOneWidget);

    // 点按 → 回调 + 收起
    await tester.tap(find.textContaining('通道不可用'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.textContaining('通道不可用'), findsNothing);

    // 新提示替换旧提示（不堆叠）
    await tester.tap(find.text('show1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('show2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第二条'), findsOneWidget);
    expect(find.textContaining('通道不可用'), findsNothing);

    // 走完自动收起 + 淡出摘除的定时器（避免测试结束时 Timer 挂起）
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('SkToast：无平台标注时不渲染前缀', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          return TextButton(
            onPressed: () => SkToast.show(context, message: '已清除全部凭据'),
            child: const Text('show'),
          );
        }),
      ),
    ));
    await tester.tap(find.text('show'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已清除全部凭据'), findsOneWidget);
    expect(find.textContaining('：'), findsNothing,
        reason: '无平台标注时不应出现「平台：」前缀');

    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
  });
}
