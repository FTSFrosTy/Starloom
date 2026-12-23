import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Neon Rain: see neonrain_scene.dart. Night blue-black glass, neon cyan
/// highlights and magenta buttons on deep, quiet slabs.
const StarTheme kNeonRain = StarTheme(
  id: 'neonrain',
  name: 'Neon Rain',
  blurb: 'A night drive in the rain: city lights slide past the wet glass, pulsing to the beat.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  trim: Trim.none,
  bg: Color(0xFF060810),
  bg2: Color(0xFF0C0F1E),
  surface: Color(0xFF1B2038),
  surfaceHi: Color(0xFF2A3256),
  panel: Color(0xFF12152A),
  text: Color(0xFFEAF2FF),
  subtext: Color(0xFFA2ACCB),
  accent: Color(0xFF4FE3F5),
  accent2: Color(0xFFD62C8C),
  cool: Color(0xFF7FB2F0),
  good: Color(0xFF4FB59A),
  danger: Color(0xFFFF5A7A),
  pebbles: [
    Color(0xFFB8357E), Color(0xFF2F8FA8), Color(0xFF6A48B8), Color(0xFFB8782F),
    Color(0xFF3A5FB0), Color(0xFF9A3FA8), Color(0xFF2FA88A), Color(0xFFA84A5F),
  ],
);
