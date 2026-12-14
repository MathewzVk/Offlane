import 'package:flutter/material.dart';

/// Ridgeline colours, light and dark.
class Pal {
  const Pal({
    required this.bg,
    required this.surf,
    required this.surf2,
    required this.line,
    required this.txt,
    required this.mut,
    required this.acc,
    required this.acc2,
    required this.warn,
    required this.onAcc,
  });

  final Color bg, surf, surf2, line, txt, mut, acc, acc2, warn, onAcc;

  static const light = Pal(
    bg: Color(0xFFF3EEE2),
    surf: Color(0xFFFBF8F1),
    surf2: Color(0xFFEFE9D9),
    line: Color(0xFFDDD5BD),
    txt: Color(0xFF262A21),
    mut: Color(0xFF6F6F5F),
    acc: Color(0xFF4A6B52),
    acc2: Color(0xFFC07A24),
    warn: Color(0xFFB0502A),
    onAcc: Color(0xFFFFFFFF),
  );

  static const dark = Pal(
    bg: Color(0xFF14130F),
    surf: Color(0xFF1E1C16),
    surf2: Color(0xFF2A2720),
    line: Color(0xFF3D392E),
    txt: Color(0xFFEFEADB),
    mut: Color(0xFFA9A290),
    acc: Color(0xFF9CC4A0),
    acc2: Color(0xFFE9B458),
    warn: Color(0xFFEE8A5A),
    onAcc: Color(0xFF14130F),
  );

  static Pal of(BuildContext context) => MediaQuery.platformBrightnessOf(context) == Brightness.dark ? dark : light;

  Color tint(Color c, [double amount = .14]) => Color.alphaBlend(c.withValues(alpha: amount), surf);

  ThemeData theme(Brightness b) => ThemeData(
        brightness: b,
        useMaterial3: true,
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(seedColor: acc, brightness: b).copyWith(primary: acc, onPrimary: onAcc, surface: surf, error: warn),
        textTheme: ThemeData(brightness: b).textTheme.apply(bodyColor: txt, displayColor: txt),
      );
}
