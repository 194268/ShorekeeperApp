import 'package:flutter/material.dart';

import 'design/effects.dart';
import 'design/tech_theme.dart';
import 'state/app_controller.dart';
import 'ui/selector_page.dart';

/// 应用根：「时空交汇处」是唯一首页（P0-1）。
///
/// 不再以登录态分流首页 —— 各平台 Shell 内自带连接/登录卡，未连接也直接
/// 进入（状态显示在星球上）。守岸人后台（守听/自动恢复）仍由 AppController
/// 启动即拉起，与本页无关。
class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  final AppController _controller = AppController();
  bool _booting = true;
  String? _bootError;

  @override
  void initState() {
    super.initState();
    _controller.init().then((_) {
      if (mounted) setState(() => _booting = false);
    }).catchError((Object e) {
      if (mounted) {
        setState(() {
          _booting = false;
          _bootError = '$e';
        });
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_booting) {
      // 唤醒屏也用「时空交汇处」色系
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Tech.bg0, Tech.bg1, Tech.bg2],
          ),
        ),
        child: const Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.hub_outlined, size: 54, color: Tech.cyan),
                SizedBox(height: 16),
                Text('正在交汇时空…', style: TextStyle(color: Tech.ink, fontSize: 14)),
              ],
            ),
          ),
        ),
      );
    }
    if (_bootError != null) {
      return Scaffold(
        backgroundColor: Tech.bg0,
        body: Center(child: Text('启动异常：$_bootError', style: const TextStyle(color: Tech.ink))),
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        // 审批等全局提示
        final snack = _controller.snackbar;
        if (snack != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text(snack)));
            _controller.clearSnackbar();
          });
        }
        return SelectorPage(controller: _controller);
      },
    );
  }
}
