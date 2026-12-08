import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/cast.dart';

/// A DNS name as labels (no compression).
List<int> name(String n) => [for (final l in n.split('.')) ...[l.length, ...utf8.encode(l)], 0];
List<int> u16(int v) => [v >> 8, v & 0xff];
List<int> record(List<int> owner, int type, List<int> data) => [...owner, ...u16(type), ...u16(0x8001), 0, 0, 0, 120, ...u16(data.length), ...data];

/// What a Chromecast answers to "_googlecast._tcp.local?".
Uint8List answer({bool cutOff = false}) {
  const service = '_googlecast._tcp.local';
  const inst = 'Chromecast-abc123._googlecast._tcp.local';
  final instName = name(inst);
  final txt = <int>[];
  for (final kv in ['id=abc123', 'md=Google Nest Mini', 'fn=Living Room speaker']) {
    txt
      ..add(kv.length)
      ..addAll(utf8.encode(kv));
  }
  final records = [
    record(name(service), 12, instName),
    record(instName, 33, [0, 0, 0, 0, ...u16(8009), ...name('abc123.local')]),
    record(instName, 16, txt),
    record(name('abc123.local'), 1, [192, 168, 1, 42]),
  ];
  final body = [
    0, 0, 0x84, 0, // id, flags: a response
    ...u16(0), ...u16(1), ...u16(0), ...u16(3), // 1 answer, 3 extra
    for (final r in records) ...r,
  ];
  return Uint8List.fromList(cutOff ? body.sublist(0, body.length - 6) : body);
}

void main() {
  test('a Chromecast answer becomes a speaker with its name and address', () {
    final found = parseCastResponseForTest(answer(), '192.168.1.42');
    expect(found, hasLength(1));
    final d = found.single;
    expect(d.name, 'Living Room speaker');
    expect(d.host, '192.168.1.42');
    expect(d.port, 8009);
    expect(d.model, 'Google Nest Mini');
    expect(d.isSpeaker, isTrue);
  });

  test('odd or cut-off packets never throw', () {
    expect(() => parseCastResponseForTest(answer(cutOff: true), '10.0.0.2'), returnsNormally);
    final full = answer();
    for (var n = 0; n < full.length; n++) {
      expect(() => parseCastResponseForTest(Uint8List.sublistView(full, 0, n), '10.0.0.2'), returnsNormally, reason: 'cut at $n');
    }
    expect(parseCastResponseForTest(Uint8List(5), '10.0.0.2'), isEmpty);
    final junk = Uint8List.fromList([0, 0, 0x84, 0, 0, 0, 0, 9, 0, 0, 0, 0, 0xC0, 0x0C, 0xC0, 0x0C]); // pointer loop
    expect(() => parseCastResponseForTest(junk, '10.0.0.2'), returnsNormally);
  });

  test('Cast messages read back the same', () {
    const payload = '{"type":"LOAD","media":{"contentId":"http://192.168.1.5:47811/f?k=Lucid Dreams.mp3"}}';
    final bytes = encodeCastMessageForTest('sender-0', 'receiver-0', 'urn:x-cast:com.google.cast.media', payload);
    final (source, ns, back) = decodeCastMessageForTest(bytes);
    expect(source, 'sender-0');
    expect(ns, 'urn:x-cast:com.google.cast.media');
    expect(back, payload);
    expect(jsonDecode(back)['type'], 'LOAD');
  });

  test('file types for the speaker', () {
    expect(castContentType('Lucid Dreams.MP3'), 'audio/mpeg');
    expect(castContentType('a.m4a'), 'audio/mp4');
    expect(castContentType('a.flac'), 'audio/flac');
    expect(castContentType('no-extension'), 'audio/mpeg');
  });
}
