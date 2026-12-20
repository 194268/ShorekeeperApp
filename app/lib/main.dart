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
/// [TapRippleScope] 在根作用域提供点击涟漪/火花特效。
class ShorekeeperApp extends StatelessWidget {
  const ShorekeeperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '守岸人',
      debugShowCheckedModeBanner: false,
      theme: Tech.theme(),
      home: TapRippleScope(
        color: Tech.cyan,
        child: const AppRoot(),
      ),
    );
  }
}
