/// In-app OAuth capture for AniList (implicit grant).
///
/// Only anilist.co pages ever load. Our koma://anilist redirect is captured
/// client-side and never fetched; its URL fragment carries the access token,
/// which this screen hands back to the caller via Navigator.pop.
library;

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../tracker/anilist/anilist_oauth.dart';

enum LoginRedirectDecision { allow, block, complete }

LoginRedirectDecision decideLoginNavigation(Uri url) {
  if (isOAuthRedirect(url)) return LoginRedirectDecision.complete;
  if (isAniListHost(url)) return LoginRedirectDecision.allow;
  return LoginRedirectDecision.block;
}

String? extractAuthorizationCodeFromUrl(String url) {
  final uri = Uri.parse(url);
  // AniList appends ?code=... as a QUERY parameter on the redirect.
  final fromQuery = uri.queryParameters['code'];
  if (fromQuery != null && fromQuery.isNotEmpty) return fromQuery;
  // Defensive: some OAuth servers use a fragment instead.
  return extractAuthorizationCode(url);
}

class AniListLoginWebview extends StatefulWidget {
  const AniListLoginWebview({super.key});

  @override
  State<AniListLoginWebview> createState() => _AniListLoginWebviewState();
}

class _AniListLoginWebviewState extends State<AniListLoginWebview> {
  late final WebViewController _controller;

  /// Once-flag so the redirect code pops exactly one route even when the
  /// platform surfaces the custom-scheme redirect through more than one
  /// callback.
  bool _completed = false;

  void _finishWithCode(String url) {
    if (_completed || !mounted) return;
    final code = extractAuthorizationCodeFromUrl(url);
    if (code == null) return; // redirect without a code: not a completion
    _completed = true;
    Navigator.of(context).pop(code);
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
              _finishWithCode(request.url);
              return NavigationDecision.prevent;
          }
        },
        // Defense-in-depth: some WebView builds deliver custom-scheme
        // redirects outside onNavigationRequest; catch the code there too.
        onPageStarted: _finishWithCode,
      ))
      ..loadRequest(buildAuthorizeUrl());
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
