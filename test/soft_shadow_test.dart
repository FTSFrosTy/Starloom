import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/widgets/soft_shadow.dart';

/// The ready-made shadow must look like the blurred rounded rectangle it
/// stands in for.
void main() {
  Future<List<int>> draw(RRect rr, Color color, double sigma, double dpr, bool cached) async {
    SoftShadow.enabled = cached;
    const w = 420, h = 300;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(dpr);
    c.drawRect(Rect.fromLTWH(0, 0, w / dpr, h / dpr), Paint()..color = const Color(0xFF203050));
    SoftShadow.drawRRect(c, rr, color, sigma, dpr: dpr);
    final img = rec.endRecording().toImageSync(w, h);
    final bytes = await img.toByteData();
    img.dispose();
    SoftShadow.enabled = true;
    return bytes!.buffer.asUint8List();
  }

  for (final (name, rr, color, sigma, dpr) in [
    ('panel', RRect.fromRectAndRadius(const Rect.fromLTWH(30, 40, 300, 180), const Radius.circular(24)), const Color(0x6B000000), 5.5, 1.0),
    ('pill at 1.25x', RRect.fromRectAndRadius(const Rect.fromLTWH(20, 30, 260, 64), const Radius.circular(32)), const Color(0x73000000), 4.2, 1.25),
    ('glow at 1.5x', RRect.fromRectAndRadius(const Rect.fromLTWH(40, 40, 180, 110), const Radius.circular(14)), const Color(0x61FFC96B), 10.2, 1.5),
    ('button at 2x', RRect.fromRectAndRadius(const Rect.fromLTWH(30, 30, 120, 80), const Radius.circular(20)), const Color(0x4D000000), 6.6, 2.0),
  ]) {
    test('soft shadow looks the same ($name)', () async {
      final a = await draw(rr, color, sigma, dpr, false);
      final b = await draw(rr, color, sigma, dpr, true);
      var worst = 0, sum = 0;
      for (var i = 0; i < a.length; i++) {
        final d = (a[i] - b[i]).abs();
        if (d > worst) worst = d;
        sum += d;
      }
      // ignore: avoid_print
      print('$name: worst $worst/255, mean ${(sum / a.length).toStringAsFixed(3)}');
      expect(worst, lessThanOrEqualTo(6));
      expect(sum / a.length, lessThan(0.3));
    });
  }

  test('a shape too small for the picture is drawn the normal way', () async {
    final rr = RRect.fromRectAndRadius(const Rect.fromLTWH(10, 10, 20, 20), const Radius.circular(10));
    final a = await draw(rr, const Color(0x6B000000), 6, 1, false);
    final b = await draw(rr, const Color(0x6B000000), 6, 1, true);
    expect(a, b);
  });
}
