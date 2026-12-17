import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import 'state/app_controller.dart';
import 'ui/pages/home_page.dart';
import 'ui/pages/login_page.dart';

/// 应用根：装配 AppController，未登录 → 登录页；已登录 → 统一会话列表。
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
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.waves, size: 56),
              SizedBox(height: 16),
              Text('守岸人正在唤醒…'),
            ],
          ),
        ),
      );
    }
    if (_bootError != null) {
      return Scaffold(
        body: Center(child: Text('启动异常：$_bootError')),
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final dshStatus = _controller.dsh.status.value;
        final loggedIn = dshStatus.auth == AuthState.authenticated;
        final page = loggedIn
            ? HomePage(controller: _controller)
            : LoginPage(controller: _controller);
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
        return page;
      },
    );
  }
}
