import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Velvet Smoke: see haze_scene.dart. Plum clay panels in a smoky room,
/// lit amber by the ember bowl.
const StarTheme kHaze = StarTheme(
  id: 'haze',
  name: 'Velvet Smoke',
  blurb: 'A clay ember bowl in a room of smoke. Kicks blow smoke rings, drops spin it into a vortex of embers.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  bg: Color(0xFF0C0810),
  bg2: Color(0xFF181019),
  surface: Color(0xFF34223A),
  surfaceHi: Color(0xFF47304F),
  panel: Color(0xFF23172A),
  text: Color(0xFFF4E9EC),
  subtext: Color(0xFFB7A4B4),
  accent: Color(0xFFFFB46E),
  accent2: Color(0xFFB0462C),
  cool: Color(0xFFA898E6),
  good: Color(0xFF6AA07E),
  danger: Color(0xFFE85A72),
  pebbles: [
    Color(0xFF7A4A86), Color(0xFFA0583E), Color(0xFF5A4A9A), Color(0xFF9A4A6A),
    Color(0xFFB07A48), Color(0xFF6A3E72), Color(0xFF8A5A9E), Color(0xFF7E4A4A),
  ],
);
