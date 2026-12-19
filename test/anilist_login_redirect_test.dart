import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/integrations/anilist_login_webview.dart';
import 'package:koma/tracker/anilist/anilist_oauth.dart';

void main() {
  test('authorize page and login pages are allowed', () {
    expect(
      decideLoginNavigation(
        Uri.parse(buildAuthorizeUrl(clientId: '999').toString()),
      ),
      LoginRedirectDecision.allow,
    );
    expect(
      decideLoginNavigation(Uri.parse('https://anilist.co/login')),
      LoginRedirectDecision.allow,
    );
  });

  test('our redirect completes; foreign hosts are blocked', () {
    expect(
      decideLoginNavigation(Uri.parse('koma://anilist#access_token=tok')),
      LoginRedirectDecision.complete,
    );
    expect(
      decideLoginNavigation(Uri.parse('koma://anilist?code=abc')),
      LoginRedirectDecision.complete,
    );
    expect(
      decideLoginNavigation(Uri.parse('https://evil.example/x')),
      LoginRedirectDecision.block,
    );
  });

  test('webview extracts implicit access_token and legacy code from redirect URL', () {
    expect(
      extractAccessTokenFromUrl(
        'koma://anilist#access_token=implicit_tok&token_type=Bearer',
      ),
      'implicit_tok',
    );
    expect(
      extractAuthorizationCodeFromUrl('koma://anilist?code=code123&state=s'),
      'code123',
    );
    expect(extractAccessTokenFromUrl('koma://anilist?state=s'), isNull);
  });
}
