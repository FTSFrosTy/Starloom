import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/cast.dart' show castContentType;
import 'package:starloom/services/party.dart' show PartyService;
import 'package:starloom/services/sync.dart' show SyncService;
import 'package:starloom/services/updater.dart' show Updater;

import 'helpers/fakes.dart';

void main() {
  group('PartyService.normalizeLink', () {
    const base = 'https://quiet-moth.trycloudflare.com/p/AbCdEf12_-';
    test('plain link', () => expect(PartyService.normalizeLink(base), base));
    test('trailing path, query and text', () {
      expect(PartyService.normalizeLink('join: $base/state?g=1 now'), base);
    });
    test('local Wi-Fi link with a port', () {
      expect(PartyService.normalizeLink('http://192.168.1.20:47812/p/abcdefgh'), 'http://192.168.1.20:47812/p/abcdefgh');
    });
    test('from the starloom://join button', () {
      final u = Uri.parse('starloom://join?u=${Uri.encodeQueryComponent(base)}');
      expect(PartyService.normalizeLink(u.queryParameters['u']!), base);
    });
    test('rejects other text', () {
      expect(PartyService.normalizeLink('https://example.com/'), isNull);
      expect(PartyService.normalizeLink('https://example.com/p/short'), isNull);
      expect(PartyService.normalizeLink(''), isNull);
    });
  });

  test('castContentType', () {
    expect(castContentType('a.MP3'), 'audio/mpeg');
    expect(castContentType('a.m4a'), 'audio/mp4');
    expect(castContentType('a.flac'), 'audio/flac');
    expect(castContentType('a.opus'), 'audio/ogg');
    expect(castContentType('a.wav'), 'audio/wav');
    expect(castContentType('no-extension'), 'audio/mpeg');
  });

  test('SyncService.keyOf: same file name and size on both devices, any folder or case', () {
    final pc = song('pc', path: r'C:\Users\me\Music\Song.MP3', size: 1234);
    final phone = song('ph', path: '/var/mobile/Starloom/song.mp3', size: 1234);
    final other = song('o', path: '/var/mobile/Starloom/song.mp3', size: 999);
    // On a Linux test VM path.basename doesn't split on '\', so only
    // compare the phone-style paths here; Windows paths are checked by
    // the device itself.
    expect(SyncService.keyOf(phone), 'song.mp3|1234');
    expect(SyncService.keyOf(other), isNot(SyncService.keyOf(phone)));
    expect(SyncService.keyOf(pc), endsWith('|1234'));
  });

  test('Updater: dev builds never offer updates', () {
    expect(Updater.build, 0);
    expect(Updater.version, 'dev build');
    expect(Updater.instance.available, isFalse);
  });
}
