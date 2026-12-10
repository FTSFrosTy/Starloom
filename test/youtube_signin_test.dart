import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/widgets/youtube_panel.dart';

void main() {
  test('Safari name follows the iPhone version', () {
    expect(iosSafariAppName('Version 18.2 (Build 22C152)'), 'Version/18.2 Mobile/15E148 Safari/604.1');
    expect(iosSafariAppName('Version 26 (Build 23A)'), 'Version/26.0 Mobile/15E148 Safari/604.1');
    expect(iosSafariAppName(''), 'Version/18.0 Mobile/15E148 Safari/604.1');
  });

  test('Google rejection pages are spotted', () {
    expect(googleRejectedSignIn('https://accounts.google.com/v3/signin/rejected?x=1'), isTrue);
    expect(googleRejectedSignIn('https://accounts.google.com/v3/signin/identifier'), isFalse);
    expect(googleRejectedSignIn('https://www.youtube.com/'), isFalse);
  });
}
