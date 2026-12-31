import 'package:flutter/material.dart';

/// 全局设计语言：「暗色科技蓝」。
///
/// 基底是近黑的深海军蓝，主光为电蓝与青蓝霓虹；所有平台页面共用这套
/// 底色/排版/玻璃材质，再由各平台 [PlatformSkin] 注入专属色相与吉祥物
/// —— 统一在「海浪 · 数据流」的暗色科技体系内。
class Tech {
  Tech._();

  // ---- 基底（深海夜 → 暗海蓝） ----
  static const Color bg0 = Color(0xFF030A18);
  static const Color bg1 = Color(0xFF071A33);
  static const Color bg2 = Color(0xFF0B2A52);

  // ---- 主光 ----
  static const Color blue = Color(0xFF2F7BFF);
  static const Color blueBright = Color(0xFF5EA2FF);
  static const Color cyan = Color(0xFF4FD8FF);

  // ---- 文本 ----
  static const Color ink = Color(0xFFE8F2FF);
  static const Color inkDim = Color(0xFF8CA6C9);
  static const Color inkFaint = Color(0xFF4F6688);

  // ---- 状态 ----
  static const Color ok = Color(0xFF3FE08B);
  static const Color warn = Color(0xFFFFB454);
  static const Color bad = Color(0xFFFF5C7A);

  // ---- 玻璃 ----
  static const double glassFill = 0.06;
  static const double glassFillStrong = 0.11;
  static const double glassStroke = 0.12;
  static const double blurChrome = 18;
  static const double blurSheet = 26;

  static const Radius radius = Radius.circular(18);

  /// 暗色科技蓝主题（全 App 唯一基底主题；平台差异用皮肤叠加）。
  static ThemeData theme() {
    const scheme = ColorScheme.dark(
      primary: blueBright,
      onPrimary: Color(0xFF03101F),
      secondary: cyan,
      onSecondary: Color(0xFF03101F),
      tertiary: Color(0xFF8B7CFF),
      surface: bg1,
      onSurface: ink,
      onSurfaceVariant: inkDim,
      error: bad,
      outline: Color(0x33FFFFFF),
      surfaceContainerHighest: Color(0xFF0E2140),
    );
    final base = ThemeData(useMaterial3: true, brightness: Brightness.dark, colorScheme: scheme);
    return base.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: bg1,
      splashFactory: InkSparkle.splashFactory,
      textTheme: const TextTheme(
        displayLarge: TextStyle(color: ink, fontWeight: FontWeight.w700, letterSpacing: -0.5),
        headlineMedium: TextStyle(color: ink, fontWeight: FontWeight.w700, letterSpacing: -0.3),
        titleLarge: TextStyle(color: ink, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(color: ink, fontWeight: FontWeight.w600),
        titleSmall: TextStyle(color: ink, fontWeight: FontWeight.w600, fontSize: 13),
        bodyLarge: TextStyle(color: ink, height: 1.5),
        bodyMedium: TextStyle(color: ink, height: 1.5),
        bodySmall: TextStyle(color: inkDim, height: 1.4),
        labelLarge: TextStyle(color: ink, fontWeight: FontWeight.w600),
        labelMedium: TextStyle(color: inkDim, fontWeight: FontWeight.w500),
        labelSmall: TextStyle(color: inkDim, fontSize: 11.5, fontWeight: FontWeight.w500),
      ),
      iconTheme: const IconThemeData(color: inkDim),
      dividerTheme: const DividerThemeData(color: Color(0x14FFFFFF), thickness: 0.6, space: 1),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 4,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: const Color(0x0DFFFFFF),
        selectedColor: const Color(0x262F7BFF),
        disabledColor: const Color(0x0DFFFFFF),
        side: const BorderSide(color: Color(0x1FFFFFFF), width: 0.6),
        labelStyle: const TextStyle(color: inkDim, fontSize: 12.5),
        secondaryLabelStyle: const TextStyle(color: blueBright, fontSize: 12.5, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        shape: const StadiumBorder(),
        showCheckmark: false,
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: Color(0xFF0E2140),
        contentTextStyle: TextStyle(color: ink, fontSize: 13.5),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
            side: BorderSide(color: Color(0x26FFFFFF))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xF20A1730),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: Color(0x26FFFFFF))),
        titleTextStyle: const TextStyle(color: ink, fontSize: 17, fontWeight: FontWeight.w700),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Color(0xF7071428),
        modalBackgroundColor: Color(0xF7071428),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0x0FFFFFFF),
        hintStyle: const TextStyle(color: inkFaint, fontSize: 14),
        prefixIconColor: inkDim,
        border: _glassBorder(const Color(0x1FFFFFFF)),
        enabledBorder: _glassBorder(const Color(0x1FFFFFFF)),
        focusedBorder: _glassBorder(const Color(0x802F7BFF)),
        errorBorder: _glassBorder(Tech.bad),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: blueBright),
      switchTheme: const SwitchThemeData(
        thumbColor: WidgetStatePropertyAll(ink),
        trackColor: WidgetStatePropertyAll(Color(0x33FFFFFF)),
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: inkDim,
        textColor: ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14))),
      ),
    );
  }

  static OutlineInputBorder _glassBorder(Color c) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: c, width: 0.8),
      );
}

/// 平台标识。
enum PlatformId { dsh, zcode, ag }

/// 平台皮肤：色相 + 背景渐变 + 吉祥物。每个平台的页面视觉只从这里取色。
///
/// 配色依据 docs/phase0/11：
/// - DSH「蓝色大肥鱼」= DeepSeek 娘：品牌蓝 `#4D6BFE` + 冰青，白围裙作留白；
/// - ZCode「黑猫狐狸娘」= 黑狐娘：ZInk 墨色体系（黑白为骨、天蓝为点缀、零彩色品牌色）；
/// - Antigravity「哈基米」= Gemini 娘：官方欢迎页星空渐变 `#060816→#173474` + 紫蓝发色 + 粉内耳。
class PlatformSkin {
  const PlatformSkin({
    required this.id,
    required this.title,
    required this.tagline,
    required this.primary,
    required this.accent,
    required this.glow,
    required this.bgTop,
    required this.bgMid,
    required this.bgBottom,
    this.secondary,
  });

  final PlatformId id;
  final String title;
  final String tagline;
  final Color primary;
  final Color accent;
  final Color glow;

  /// 第二点缀色（推理块 / 异色瞳 / 发饰）。
  final Color? secondary;
  final Color bgTop;
  final Color bgMid;
  final Color bgBottom;

  static const dsh = PlatformSkin(
    id: PlatformId.dsh,
    title: 'DSH',
    tagline: '蓝色大肥鱼 · DeepSeek Harness',
    primary: Color(0xFF5B9DFF),
    accent: Color(0xFF9FE8FF),
    glow: Color(0xFF4D6BFE),
    secondary: Color(0xFF8FB8FF),
    bgTop: Color(0xFF030B1E),
    bgMid: Color(0xFF071F4A),
    bgBottom: Color(0xFF0B3C82),
  );

  static const zcode = PlatformSkin(
    id: PlatformId.zcode,
    title: 'ZCode',
    tagline: '黑猫狐狸娘 · Remote',
    primary: Color(0xFFF2F2F3),
    accent: Color(0xFF38BDF8),
    glow: Color(0xFF60A5FA),
    secondary: Color(0xFFA78BFA),
    bgTop: Color(0xFF08090A),
    bgMid: Color(0xFF141516),
    bgBottom: Color(0xFF202329),
  );

  static const ag = PlatformSkin(
    id: PlatformId.ag,
    title: 'Antigravity',
    tagline: '哈基米 · 星海工坊',
    primary: Color(0xFFA78BFA),
    accent: Color(0xFF67E8F9),
    glow: Color(0xFF7C6BFF),
    secondary: Color(0xFFF5A0C8),
    bgTop: Color(0xFF060816),
    bgMid: Color(0xFF0B1333),
    bgBottom: Color(0xFF12245A),
  );

  /// VCP 平台皮肤（复测 #17 项 5：仅统一搜索/列表角标用——主页轮播 `all`
  /// 仍是三平台，VCP 经 VCP orb 进入）。
  static const vcp = PlatformSkin(
    id: PlatformId.ag,
    title: 'VCP',
    tagline: '黑海岸 · VCPChat',
    primary: Color(0xFF4FD8FF),
    accent: Color(0xFF8CF1FF),
    glow: Color(0xFF2BA3C9),
    bgTop: Color(0xFF04121C),
    bgMid: Color(0xFF062033),
    bgBottom: Color(0xFF0A3050),
  );

  static const List<PlatformSkin> all = [dsh, zcode, ag];

  static PlatformSkin of(PlatformId id) => all.firstWhere((s) => s.id == id);

  List<Color> get background => [bgTop, bgMid, bgBottom];

  /// 页面文字主色（ZCode 皮肤主色即白，其余平台用全局 ink）。
  Color get ink => Tech.ink;
}

extension TechThemeX on ThemeData {
  Color get techInk => Tech.ink;
  Color get techInkDim => Tech.inkDim;
}
