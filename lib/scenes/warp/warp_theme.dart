import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Warp Drive: deep navy and indigo, with the nebula's magenta and teal as
/// accents. See warp_scene.dart.
const StarTheme kWarp = StarTheme(
  id: 'warp',
  name: 'Warp Drive',
  blurb: 'Fly through a deep-space nebula; the stars streak to warp on the drop.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  bg: Color(0xFF070A1C),
  bg2: Color(0xFF0E1230),
  surface: Color(0xFF242B5A),
  surfaceHi: Color(0xFF343D78),
  panel: Color(0xFF161B42),
  text: Color(0xFFEEF0FF),
  subtext: Color(0xFFA4AED8),
  accent: Color(0xFF62E0F4),
  accent2: Color(0xFFC2389A),
  cool: Color(0xFF8FB2F2),
  good: Color(0xFF4FA88A),
  danger: Color(0xFFF0587A),
  pebbles: [
    Color(0xFF5B4BA8), Color(0xFF3A6AB0), Color(0xFFA64A92), Color(0xFF2F8C9A),
    Color(0xFF7A5AC8), Color(0xFF4A58A0), Color(0xFFB0507A), Color(0xFF3C8AB8),
  ],
);
