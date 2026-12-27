import 'dart:async';

import 'package:flutter/material.dart';

import '../design/tech_theme.dart';

/// 复测 #14 项 1 —— 统一「平台标注轻提示」。
///
/// 用户要求：App 局内提示框要说明**哪个平台出现了什么提示**
/// （「DSH：回复完成」「ZCode：通道不可用」），点按可跳转目标平台，
/// 且尺寸要小、不遮挡全屏。旧实现是浮动 SnackBar——长错误文案折成
/// 多行后能占掉小半屏，且不带平台语境。
///
/// 形态：顶部居中小胶囊（单行、最多 2 行、宽 ≤86% 屏、12px 字号），
/// 2.6s 自动收起，新提示替换旧提示（不堆叠）。展示层只有这一个入口，
/// 横幅/审批/错误/操作反馈全部走它。
class SkToast {
  SkToast._();

  static _ToastEntry? _current;

  static void show(
    BuildContext context, {
    String? platform,
    required String message,
    VoidCallback? onTap,
    bool error = false,
    Duration duration = const Duration(milliseconds: 2600),
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _current?.dismiss();
    final entry = _ToastEntry(
      overlay: overlay,
      platform: platform,
      message: message,
      onTap: onTap,
      error: error,
      duration: duration,
    );
    _current = entry;
    entry.show();
  }
}

/// 平台标签 → 提示胶囊点缀色（与各 Shell 皮肤一致）。
Color platformToastAccent(String? platform, {bool error = false}) {
  if (error) return Tech.warn;
  return switch (platform) {
    'DSH' => PlatformSkin.dsh.accent,
    'ZCode' => PlatformSkin.zcode.accent,
    'AG' || 'Antigravity' => PlatformSkin.ag.primary,
    'VCP' => const Color(0xFF3FE0B8),
    _ => Tech.cyan,
  };
}

class _ToastEntry {
  _ToastEntry({
    required OverlayState overlay,
    required this.platform,
    required this.message,
    required this.onTap,
    required this.error,
    required this.duration,
  }) : _overlay = overlay;

  final OverlayState _overlay;
  final String? platform;
  final String message;
  final VoidCallback? onTap;
  final bool error;
  final Duration duration;

  OverlayEntry? _entry;
  bool _shown = false;
  Timer? _hide;
  final ValueNotifier<bool> _visible = ValueNotifier(false);

  void show() {
    _entry = OverlayEntry(
      builder: (_) => SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ValueListenableBuilder<bool>(
              valueListenable: _visible,
              builder: (context, visible, child) => AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                opacity: visible ? 1 : 0,
                child: child,
              ),
              child: _ToastCapsule(
                platform: platform,
                message: message,
                error: error,
                onTap: () {
                  dismiss();
                  onTap?.call();
                },
              ),
            ),
          ),
        ),
      ),
    );
    _overlay.insert(_entry!);
    _shown = true;
    // 下一帧再可见，保证淡入动画生效
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visible.value = true;
    });
    _hide = Timer(duration, dismiss);
  }

  void dismiss() {
    _hide?.cancel();
    _hide = null;
    if (SkToast._current == this) SkToast._current = null;
    if (!_shown || _entry == null) return;
    final entry = _entry!;
    _entry = null;
    _visible.value = false;
    // 等淡出动画走完再摘除
    Timer(const Duration(milliseconds: 200), () => entry.remove());
  }
}

/// 提示胶囊本体（横幅与轻提示共用同一视觉语言）。
class _ToastCapsule extends StatelessWidget {
  const _ToastCapsule({
    required this.platform,
    required this.message,
    required this.error,
    this.onTap,
  });

  final String? platform;
  final String message;
  final bool error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = platformToastAccent(platform, error: error);
    return Material(
      color: Colors.transparent,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.86),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xF20B1220),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: accent.withValues(alpha: 0.5), width: 0.8),
            boxShadow: [
              BoxShadow(color: accent.withValues(alpha: 0.16), blurRadius: 14),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                error
                    ? Icons.error_outline_rounded
                    : Icons.info_outline_rounded,
                size: 13,
                color: accent,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    children: [
                      if (platform != null && platform!.isNotEmpty)
                        TextSpan(
                          text: '$platform：',
                          style: TextStyle(
                            color: accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      TextSpan(
                        text: message,
                        style: const TextStyle(
                          color: Tech.ink,
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
