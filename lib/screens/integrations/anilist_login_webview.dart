/// In-app OAuth capture for AniList (implicit grant).
///
/// Only anilist.co pages ever load. Our koma://anilist redirect is captured
/// client-side and never fetched; its URL fragment carries the access token,
/// which this screen hands back to the caller via Navigator.pop.
library;

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../tracker/anilist/anilist_oauth.dart';

enum LoginRedirectDecision { allow, block, complete }

class AniListOAuthResult {
  const AniListOAuthResult({
    required this.value,
    required this.isAccessToken,
  });

  final String value;
  final bool isAccessToken;
}

LoginRedirectDecision decideLoginNavigation(Uri url) {
  if (isOAuthRedirect(url)) return LoginRedirectDecision.complete;
  if (isAniListHost(url)) return LoginRedirectDecision.allow;
  return LoginRedirectDecision.block;
}

String? extractAccessTokenFromUrl(String url) => extractAccessToken(url);

String? extractAuthorizationCodeFromUrl(String url) {
  final uri = Uri.parse(url);
  // AniList appends ?code=... as a QUERY parameter on the redirect.
  final fromQuery = uri.queryParameters['code'];
  if (fromQuery != null && fromQuery.isNotEmpty) return fromQuery;
  // Defensive: some OAuth servers use a fragment instead.
  return extractAuthorizationCode(url);
}

class AniListLoginWebview extends StatefulWidget {
  const AniListLoginWebview({super.key, this.clientId});

  final String? clientId;

  @override
  State<AniListLoginWebview> createState() => _AniListLoginWebviewState();
}

class _AniListLoginWebviewState extends State<AniListLoginWebview> {
  late final WebViewController _controller;

  /// Once-flag so the redirect token pops exactly one route even when the
  /// platform surfaces the custom-scheme redirect through more than one
  /// callback.
  bool _completed = false;

  void _finishWithToken(String url) {
    if (_completed || !mounted) return;
    final token = extractAccessTokenFromUrl(url);
    if (token != null) {
      _completed = true;
      Navigator.of(context).pop(
        AniListOAuthResult(value: token, isAccessToken: true),
      );
      return;
    }
    final code = extractAuthorizationCodeFromUrl(url);
    if (code == null) return; // redirect without token/code: not a completion
    _completed = true;
    Navigator.of(context).pop(
      AniListOAuthResult(value: code, isAccessToken: false),
    );
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final decision =
              decideLoginNavigation(Uri.parse(request.url));
          switch (decision) {
            case LoginRedirectDecision.allow:
              return NavigationDecision.navigate;
            case LoginRedirectDecision.block:
              return NavigationDecision.prevent;
            case LoginRedirectDecision.complete:
              _finishWithToken(request.url);
              return NavigationDecision.prevent;
          }
        },
        // Defense-in-depth: some WebView builds deliver custom-scheme
        // redirects outside onNavigationRequest; catch the token there too.
        onPageStarted: _finishWithToken,
      ))
      ..loadRequest(buildAuthorizeUrl(clientId: widget.clientId));
  }

  Future<void> _handlePopInvoked(bool didPop, Object? _) async {
    if (didPop) return;
    bool canBack = false;
    try {
      canBack = await _controller.canGoBack();
    } catch (_) {
      canBack = false;
    }
    if (!mounted) return;
    if (canBack) {
      await _controller.goBack();
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handlePopInvoked,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Connect AniList'),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel')),
          ],
        ),
        body: WebViewWidget(controller: _controller),
      ),
    );
  }
}
