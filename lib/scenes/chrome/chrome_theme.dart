import 'dart:ui' show Color;

import '../../theme/palette.dart';

/// Liquid Chrome: see chrome_scene.dart. Liquid-glass panels (smoked, with a
/// hairline silver edge; see [Skin.liquid]) over a pool of liquid metal;
/// silver on near-black with an electric cyan and violet.
const StarTheme kChrome = StarTheme(
  id: 'chrome',
  name: 'Liquid Chrome',
  blurb: 'A pool of liquid chrome: ferrofluid spikes rise with the 808, kicks ripple it.',
  dark: true,
  backdrop: BackdropKind.scene,
  skin: Skin.liquid,
  motes: MoteStyle.none,
  bg: Color(0xFF05060A),
  bg2: Color(0xFF0B0D13),
  surface: Color(0xFF1C2130),
  surfaceHi: Color(0xFF2A3246),
  panel: Color(0xFF11141D),
  text: Color(0xFFEEF3FA),
  subtext: Color(0xFFA6B1C4),
  accent: Color(0xFF5CE1FF),
  accent2: Color(0xFF7457F0),
  cool: Color(0xFFB8C6DC),
  good: Color(0xFF45C08A),
  danger: Color(0xFFFF5C7A),
  pebbles: [
    Color(0xFF3E6E9A), Color(0xFF6A4EC0), Color(0xFF2E8AA6), Color(0xFF9A4EA8),
    Color(0xFF4E7A8A), Color(0xFF5A5AB8), Color(0xFF7A8698), Color(0xFF3A5E9E),
  ],
);
