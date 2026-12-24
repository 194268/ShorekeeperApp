import 'package:flutter/material.dart';

import 'app_root.dart';
import 'design/effects.dart';
import 'design/tech_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ShorekeeperApp());
}

/// 守岸人 —— 「暗色科技蓝」主题装配。
///
/// 全局唯一基底主题（Tech.theme）；平台差异由 PlatformSkin 在页面内叠加。
/// [TapRippleScope] 在根作用域提供点击特效（触点画面扭曲 + 波纹扩散）；
/// [TouchGlowScope] 在 builder 层提供全局滑动反馈（跟手光轨/边缘辉光/触觉，
/// 覆盖所有推入路由）；[TechScrollBehavior] 全局滚动惯性回弹；
/// 边缘反馈在列表容器包 [TechScrollFeedback]。
class ShorekeeperApp extends StatelessWidget {
  const ShorekeeperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '守岸人',
      debugShowCheckedModeBanner: false,
      theme: Tech.theme(),
      scrollBehavior: const TechScrollBehavior(),
      builder: (context, child) => TouchGlowScope(
        color: Tech.cyan,
        child: child ?? const SizedBox.shrink(),
      ),
      home: TapRippleScope(
        color: Tech.cyan,
        child: const AppRoot(),
      ),
    );
  }
}
