import 'package:flutter/material.dart';

/// Apex Ride brand: deep ink with an amber-orange accent.
class Brand {
  static const accent = Color(0xFFFF6B2C);
  static const ink = Color(0xFF111827);
  static const offer = Color(0xFF4F46E5);
  static const success = Color(0xFF16A34A);
}

ThemeData buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: Brand.accent, brightness: brightness, primary: Brand.accent);
  final dark = brightness == Brightness.dark;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xFF0B0F17) : Colors.white,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF0B0F17) : Colors.white,
      foregroundColor: dark ? Colors.white : Brand.ink,
      elevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: dark ? Colors.white : Brand.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Brand.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1F2937) : const Color(0xFFF1F3F5),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
    ),
  );
}

Color surfaceMuted(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1F2937) : const Color(0xFFF1F3F5);
