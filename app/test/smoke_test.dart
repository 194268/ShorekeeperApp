// 冒烟：「时空交汇处」首页可渲染 —— 平台轮盘 + 无 URL 输入框（P0-1/P0-3 硬性约束）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/state/app_controller.dart';
import 'package:shorekeeper_app/ui/selector_page.dart';

void main() {
  testWidgets('首页是时空交汇处：三星球轮盘 + VCP 入口，无 URL 输入框', (tester) async {
    final controller = AppController();
    await tester.pumpWidget(
      MaterialApp(home: SelectorPage(controller: controller)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('时空交汇处  ·  ‹ 滑动选择 · 点击进入 ›'), findsOneWidget);
    // 前两个平台直接可见
    expect(find.text('DSH'), findsWidgets);
    expect(find.text('ZCode'), findsWidgets);
    // 首页绝不再是 URL 输入框
    expect(find.byType(TextField), findsNothing);
    // Tailscale + 设置入口在底部
    expect(find.text('Tailscale'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('滑动轮盘露出第三个平台（Antigravity）', (tester) async {
    final controller = AppController();
    await tester.pumpWidget(
      MaterialApp(home: SelectorPage(controller: controller)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.fling(find.byType(PageView), const Offset(-500, 0), 3000);
    // 背景动效永不静止，用定步推进代替 pumpAndSettle
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Antigravity'), findsWidgets);
    controller.dispose();
  });
}
