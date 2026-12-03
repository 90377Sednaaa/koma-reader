import 'package:koma/screens/integrations/anilist_login_webview.dart';
import 'package:koma/tracker/anilist/anilist_oauth.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('authorize page and login pages are allowed', () {
    expect(decideLoginNavigation(Uri.parse(buildAuthorizeUrl().toString())),
        LoginRedirectDecision.allow);
    expect(decideLoginNavigation(Uri.parse('https://anilist.co/login')),
        LoginRedirectDecision.allow);
  });

  test('our redirect completes; foreign hosts are blocked', () {
    expect(
        decideLoginNavigation(Uri.parse('koma://anilist?code=abc')),
        LoginRedirectDecision.complete);
    expect(decideLoginNavigation(Uri.parse('https://evil.example/x')),
        LoginRedirectDecision.block);
  });

  test('webview extracts the authorization code from the redirect URL', () {
    final code =
        extractAuthorizationCodeFromUrl('koma://anilist?code=code123&state=s');
    expect(code, 'code123');
    expect(extractAuthorizationCodeFromUrl('koma://anilist?state=s'), isNull);
  });
}
