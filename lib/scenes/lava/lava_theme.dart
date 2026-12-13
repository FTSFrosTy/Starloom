import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Lava Lamp: molten magenta-and-orange wax in deep purple liquid (see
/// lava_scene.dart).
const StarTheme kLava = StarTheme(
  id: 'lava',
  name: 'Lava Lamp',
  blurb: 'Molten clay blobs rising and splitting with the bass.',
  dark: true,
  backdrop: BackdropKind.scene,
  motes: MoteStyle.none,
  bg: Color(0xFF0D0614),
  bg2: Color(0xFF1A0B22),
  surface: Color(0xFF341841),
  surfaceHi: Color(0xFF4A2058),
  panel: Color(0xFF24102E),
  text: Color(0xFFFFEEF2),
  subtext: Color(0xFFCDA9C4),
  accent: Color(0xFFFF8F52),
  accent2: Color(0xFFD9306F),
  cool: Color(0xFFB79CFF),
  good: Color(0xFF6FBF8A),
  danger: Color(0xFFFF5A6E),
  pebbles: [
    Color(0xFFB0306A),
    Color(0xFFD9653A),
    Color(0xFF7A3A9A),
    Color(0xFFC94A5A),
    Color(0xFF9A2E80),
    Color(0xFFE08A48),
    Color(0xFF5E3A8E),
    Color(0xFFB85A7A),
  ],
);
