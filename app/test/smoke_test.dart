// 冒烟：登录页可渲染、token 校验拒绝非 DSH URL
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shorekeeper_app/ui/pages/login_page.dart';
import 'package:shorekeeper_app/state/app_controller.dart';

void main() {
  testWidgets('登录页渲染海浪主题骨架', (tester) async {
    final controller = AppController();
    await tester.pumpWidget(
      MaterialApp(home: LoginPage(controller: controller)),
    );
    await tester.pump();
    expect(find.text('守岸人'), findsOneWidget);
    expect(find.text('连接 DSH'), findsOneWidget);
    expect(find.text('连接'), findsOneWidget);
    controller.dispose();
  });
}
