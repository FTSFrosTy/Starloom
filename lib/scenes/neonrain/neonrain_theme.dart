import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Neon Rain: see neonrain_scene.dart.
const StarTheme kNeonRain = StarTheme(
  id: 'neonrain',
  name: 'Neon Rain',
  blurb: 'Rain on the window, city lights blurred behind it, pulsing to the beat.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  bg: Color(0xFF0B0A12),
  bg2: Color(0xFF15131F),
  surface: Color(0xFF2E2A40),
  surfaceHi: Color(0xFF3E3856),
  panel: Color(0xFF1E1B2C),
  text: Color(0xFFEEE8F6),
  subtext: Color(0xFFA9A3BA),
  accent: Color(0xFFB98CFF),
  accent2: Color(0xFF8A4CE0),
  cool: Color(0xFF8FB8E8),
  good: Color(0xFF5A9A72),
  danger: Color(0xFFE0566E),
  pebbles: [
    Color(0xFF6A4E9A), Color(0xFF4E6A9A), Color(0xFF9A4E7A), Color(0xFF4E8A7A),
    Color(0xFF8A6A4E), Color(0xFF5A5AA0), Color(0xFFA0506A), Color(0xFF4A7AA0),
  ],
);
