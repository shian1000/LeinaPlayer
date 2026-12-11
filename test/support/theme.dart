import 'package:flutter/material.dart';
import 'package:music_database_app/src/app_icons.dart';
import 'package:music_database_app/src/theme.dart';

/// A plain dark palette with the given switches, for widget tests of theme-dependent looks.
AppPalette testPalette({
  bool panelHeaders = true,
  bool gripHeaders = false,
  bool chamfered = false,
  AppIconStyle iconStyle = AppIconStyle.filled,
}) => AppPalette(
  background: const Color(0xFF000000),
  surface: const Color(0xFF111111),
  surfaceHigh: const Color(0xFF222222),
  chip: const Color(0xFF333333),
  accent: const Color(0xFF00FFFF),
  onAccent: const Color(0xFF000000),
  textPrimary: const Color(0xFFFFFFFF),
  textSecondary: const Color(0xFFAAAAAA),
  badge: const Color(0xFFFFCC00),
  divider: const Color(0xFF444444),
  navBar: const Color(0xFF000000),
  snackBackground: const Color(0xFF111111),
  snackForeground: const Color(0xFFFFFFFF),
  coverColors: const [Color(0xFF123456), Color(0xFF654321)],
  likedGradient: const [Color(0xFF123456), Color(0xFF654321)],
  outline: const Color(0xFF2B5B7E),
  rounded: false,
  panelHeaders: panelHeaders,
  gripHeaders: gripHeaders,
  chamfered: chamfered,
  iconStyle: iconStyle,
);
