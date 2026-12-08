import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/updater.dart';

// The shape tool/release_notes.py writes for the `latest` release.
const _body = '''
**PC:** Starloom updates itself. Open it and press **Update** when the pill shows up.

**iPhone:** download `Starloom.ipa` below on your PC.

Build 44 · abc1234

## What's new

### Build 44 · Dec 1, 2026
- Updates from GitHub: What's new from commit notes
- Parties: tell guests when the party ends

### Build 43 · Nov 30, 2026
- Add unit tests
''';

void main() {
  test('latest build is the first "Build N"', () {
    expect(Updater.parseLatestBuild(_body), 44);
    expect(Updater.parseLatestBuild('Build 40 · 8536900'), 40);
    expect(Updater.parseLatestBuild('no number here'), isNull);
  });

  test('iPhone reads its own build line, PC ignores it', () {
    const body = 'Build 50 · abc1234\niPhone app: build 44\n\n### Build 50 · Dec 2, 2026\n- x';
    expect(Updater.parseLatestBuild(body), 50);
    expect(Updater.parseIphoneBuild(body), 44);
    expect(Updater.parseIphoneBuild(_body), isNull);
  });

  test('notes split per build, newest first', () {
    final notes = Updater.parseNotes(_body);
    expect(notes.map((n) => n.build), [44, 43]);
    expect(notes.first.date, 'Dec 1, 2026');
    expect(notes.first.lines, [
      "Updates from GitHub: What's new from commit notes",
      'Parties: tell guests when the party ends',
    ]);
    expect(notes.last.lines, ['Add unit tests']);
  });

  test('old release bodies without notes parse to nothing', () {
    expect(Updater.parseNotes('Build 40 · 8536900'), isEmpty);
  });

  test('SideStore link adds the source from the latest release', () {
    final u = Updater.sideStoreAddSource;
    expect(u.scheme, 'sidestore');
    expect(u.host, 'source');
    expect(u.queryParameters['url'], Updater.sourceUrl);
    expect(Updater.sourceUrl, endsWith('/releases/latest/download/starloom-source.json'));
  });
}
