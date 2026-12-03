import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/youtube_account.dart';

void main() {
  test('parseGoogleAccounts finds the signed-in email', () {
    expect(parseGoogleAccounts('["gaia.l.a.r",[["gaia.l.a",1,"Jo Doe","jo@example.com","https://x",1,1,0]]]'), 'jo@example.com');
    expect(parseGoogleAccounts('["gaia.l.a.r",[]]'), isNull);
    expect(parseGoogleAccounts(''), isNull);
  });

  test('parseYouTubeProbe reads sign-in and the Premium logo', () {
    expect(parseYouTubeProbe('{"li":true,"icon":"YOUTUBE_PREMIUM_LOGO"}'), (loggedIn: true, premium: true));
    expect(parseYouTubeProbe('{"li":true,"icon":"YOUTUBE_LOGO"}'), (loggedIn: true, premium: false));
    expect(parseYouTubeProbe('{"li":false,"icon":""}'), (loggedIn: false, premium: null));
    expect(parseYouTubeProbe('junk'), (loggedIn: null, premium: null));
  });
}
