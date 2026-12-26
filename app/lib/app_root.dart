import 'dart:async';

import 'package:flutter/material.dart';

import 'design/effects.dart' show BouncyPress;
import 'design/tech_theme.dart';
import 'notify/completion_notify.dart';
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
  StreamSubscription<ReplyCompletion>? _bannerSub;
  ReplyCompletion? _banner;
  Timer? _bannerHide;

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
    // 回复完成提醒（复测 #12）：前台顶部横幅，4s 自动收起
    _bannerSub = _controller.completionNotify.banners.listen((c) {
      if (!mounted) return;
      setState(() => _banner = c);
      _bannerHide?.cancel();
      _bannerHide = Timer(const Duration(milliseconds: 4200), () {
        if (mounted) setState(() => _banner = null);
      });
    });
  }

  @override
  void dispose() {
    _bannerSub?.cancel();
    _bannerHide?.cancel();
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
        return Stack(
          children: [
            SelectorPage(controller: _controller),
            // 回复完成横幅（复测 #12）：顶部浮层，点按收起
            AnimatedSlide(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              offset: _banner == null ? const Offset(0, -1.4) : Offset.zero,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                  child: _banner == null
                      ? const SizedBox(width: double.maxFinite)
                      : _ReplyBanner(
                          data: _banner!,
                          onDismiss: () {
                            _bannerHide?.cancel();
                            setState(() => _banner = null);
                          },
                        ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 回复完成横幅：平台 · 标题 + 状态 + 摘要（复测 #12）。
class _ReplyBanner extends StatelessWidget {
  const _ReplyBanner({required this.data, required this.onDismiss});

  final ReplyCompletion data;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return BouncyPress(
      scale: 0.98,
      onTap: onDismiss,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
        decoration: BoxDecoration(
          color: const Color(0xE6030A18),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Tech.cyan.withValues(alpha: 0.45), width: 0.8),
          boxShadow: [
            BoxShadow(color: Tech.cyan.withValues(alpha: 0.18), blurRadius: 22),
          ],
        ),
        child: Row(
          children: [
            const Icon(Icons.task_alt_rounded, size: 18, color: Tech.cyan),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${data.platform} · ${data.title}  ${data.status}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Tech.ink, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  if (data.snippet != null && data.snippet!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      data.snippet!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Tech.inkDim, fontSize: 11.5, height: 1.3),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onDismiss,
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(Icons.close_rounded, size: 15, color: Tech.inkFaint),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
