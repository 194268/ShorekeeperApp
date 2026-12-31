import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart' as core;

/// 「数据流 / 海浪」主题色彩 Token（docs/phase0/06-ui-theme.md）。
///
/// 所有界面组件从这里取色；ColorScheme.fromSeed 仅做无障碍兜底。
/// 铁律：不得出现与主题无关的默认 Material 配色或纯色背景。
class OceanTokens {
  OceanTokens._();

  // ---- 浅色（海沫白 → 浅天蓝） ----
  static const Color bgTopLight = Color(0xFFF0FDFA);
  static const Color bgBottomLight = Color(0xFFE0F2FE);
  static const Color accentLight = Color(0xFF14B8A6);
  static const Color accent2Light = Color(0xFF3B82F6);

  // ---- 深色（深海夜 → 暗海蓝） ----
  static const Color bgTopDark = Color(0xFF0F172A);
  static const Color bgBottomDark = Color(0xFF1E293B);
  static const Color accentDark = Color(0xFF5EEAD4);
  static const Color accent2Dark = Color(0xFF60A5FA);

  // ---- 状态色（双主题共用） ----
  static const Color stateConnecting = Color(0xFFF59E0B);
  static const Color stateConnected = Color(0xFF14B8A6);
  static const Color stateBroken = Color(0xFFF87171);

  // ---- 文本 ----
  static const Color inkLight = Color(0xFF0B3A42);
  static const Color inkSubLight = Color(0xFF43606B);
  static const Color inkDark = Color(0xFFE3F2F5);
  static const Color inkSubDark = Color(0xFF9FBAC4);

  // ---- 玻璃（dsh-Go 参数向蓝绿偏移 3%） ----
  // 浅色: chrome white .70 blur18 / sheet .82 blur24 / card .62 / pill .55
  static const double glassChromeFillLight = 0.70;
  static const double glassSheetFillLight = 0.82;
  static const double glassCardFillLight = 0.62;
  static const double glassPillFillLight = 0.55;
  static const double glassBlurLight = 18;
  static const double glassBlurSheetLight = 24;

  // 深色: chrome #0F172A@.72 / sheet @.86 / card white@.05 / pill white@.06
  static const double glassChromeFillDark = 0.72;
  static const double glassSheetFillDark = 0.86;
  static const double glassCardFillDark = 0.05;
  static const double glassPillFillDark = 0.06;
  static const double glassBlurDark = 18;
  static const double glassBlurSheetDark = 24;

  // hairline：浅 ink@.08 rim white@.85 ｜ 深 white@.09
  static const double hairlineAlpha = 0.08;
  static const double hairlineAlphaDark = 0.09;
  static const double rimAlpha = 0.85;

  /// 平台角标色：三平台同色系内以色相区分。
  static Color platformColor(AgentPlatformLike p, Brightness b) => switch (p) {
        AgentPlatformLike.dsh =>
          b == Brightness.light ? const Color(0xFF2563EB) : const Color(0xFF60A5FA),
        AgentPlatformLike.zcode =>
          b == Brightness.light ? const Color(0xFF0D9488) : const Color(0xFF5EEAD4),
        AgentPlatformLike.antigravity =>
          b == Brightness.light ? const Color(0xFF3B82F6) : const Color(0xFF93C5FD),
      };
}

/// 避免 theme 层 import core 的循环——平台判别用本地枚举镜像。
enum AgentPlatformLike { dsh, zcode, antigravity }

extension OceanThemeX on ThemeData {
  /// 主题渐变背景两端的颜色。
  (Color, Color) get oceanBackground => brightness == Brightness.light
      ? (OceanTokens.bgTopLight, OceanTokens.bgBottomLight)
      : (OceanTokens.bgTopDark, OceanTokens.bgBottomDark);

  Color get oceanAccent =>
      brightness == Brightness.light ? OceanTokens.accentLight : OceanTokens.accentDark;

  Color get oceanAccent2 =>
      brightness == Brightness.light ? OceanTokens.accent2Light : OceanTokens.accent2Dark;

  Color get oceanInk =>
      brightness == Brightness.light ? OceanTokens.inkLight : OceanTokens.inkDark;

  Color get oceanInkSub =>
      brightness == Brightness.light ? OceanTokens.inkSubLight : OceanTokens.inkSubDark;

  double get glassCardFill => brightness == Brightness.light
      ? OceanTokens.glassCardFillLight
      : OceanTokens.glassCardFillDark;

  double get glassPillFill => brightness == Brightness.light
      ? OceanTokens.glassPillFillLight
      : OceanTokens.glassPillFillDark;

  /// 平台角标色（core 枚举 → 色板）。
  Color platformAccent(core.AgentPlatform p) => OceanTokens.platformColor(
      switch (p) {
        core.AgentPlatform.dsh => AgentPlatformLike.dsh,
        core.AgentPlatform.zcode => AgentPlatformLike.zcode,
        core.AgentPlatform.antigravity => AgentPlatformLike.antigravity,
        // VCP 无自有色板——按 AG 档处理（角标蓝色系，复测 #17 项 5）。
        core.AgentPlatform.vcp => AgentPlatformLike.antigravity,
      },
      brightness);
}
