import 'package:flutter/material.dart';

import 'app_root.dart';
import 'theme/ocean_tokens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ShorekeeperApp());
}

/// 海浪主题的 MaterialApp 装配。
class ShorekeeperApp extends StatelessWidget {
  const ShorekeeperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '守岸人',
      debugShowCheckedModeBanner: false,
      theme: _oceanTheme(Brightness.light),
      darkTheme: _oceanTheme(Brightness.dark),
      home: const AppRoot(),
    );
  }

  ThemeData _oceanTheme(Brightness b) {
    final isLight = b == Brightness.light;
    final seed = isLight ? OceanTokens.accentLight : OceanTokens.accentDark;
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: b).copyWith(
      primary: isLight ? OceanTokens.accentLight : OceanTokens.accentDark,
      secondary: isLight ? OceanTokens.accent2Light : OceanTokens.accent2Dark,
      error: OceanTokens.stateBroken,
      surface: isLight ? OceanTokens.bgBottomLight : OceanTokens.bgBottomDark,
    );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      brightness: b,
      textTheme: TextTheme(
        titleLarge: TextStyle(
            color: isLight ? OceanTokens.inkLight : OceanTokens.inkDark,
            fontWeight: FontWeight.w700),
        titleMedium: TextStyle(
            color: isLight ? OceanTokens.inkLight : OceanTokens.inkDark,
            fontWeight: FontWeight.w600),
        bodyMedium: TextStyle(
            color: isLight ? OceanTokens.inkSubLight : OceanTokens.inkSubDark),
        labelSmall: TextStyle(
            color: isLight ? OceanTokens.inkSubLight : OceanTokens.inkSubDark),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: isLight ? OceanTokens.inkLight : OceanTokens.inkDark,
        elevation: 0,
        centerTitle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isLight
            ? Colors.white.withValues(alpha: OceanTokens.glassPillFillLight)
            : Colors.white.withValues(alpha: OceanTokens.glassPillFillDark),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(
            color: isLight
                ? OceanTokens.inkLight.withValues(alpha: OceanTokens.hairlineAlpha)
                : Colors.white.withValues(alpha: OceanTokens.hairlineAlphaDark),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(
            color: isLight
                ? OceanTokens.inkLight.withValues(alpha: OceanTokens.hairlineAlpha)
                : Colors.white.withValues(alpha: OceanTokens.hairlineAlphaDark),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: isLight ? OceanTokens.accentLight : OceanTokens.accentDark),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
      dividerTheme: DividerThemeData(
        color: isLight
            ? OceanTokens.inkLight.withValues(alpha: 0.06)
            : Colors.white.withValues(alpha: 0.08),
        thickness: 0.5,
      ),
    );
  }
}
