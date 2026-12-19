/// In-app OAuth2 PKCE capture for MyAnimeList (zero client secret).
library;

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../tracker/mal/mal_oauth.dart';

enum MalLoginRedirectDecision { allow, block, complete }

class MalOAuthResult {
  const MalOAuthResult({
    required this.code,
    required this.codeVerifier,
  });

  final String code;
  final String codeVerifier;
}

MalLoginRedirectDecision decideMalLoginNavigation(Uri url) {
  if (isMalOAuthRedirect(url)) return MalLoginRedirectDecision.complete;
  if (isMalAuthHost(url)) return MalLoginRedirectDecision.allow;
  return MalLoginRedirectDecision.block;
}

class MalLoginWebview extends StatefulWidget {
  const MalLoginWebview({
    super.key,
    this.clientId,
    this.codeVerifier,
  });

  final String? clientId;
  final String? codeVerifier;

  @override
  State<MalLoginWebview> createState() => _MalLoginWebviewState();
}

class _MalLoginWebviewState extends State<MalLoginWebview> {
  late final String _verifier =
      widget.codeVerifier ?? generateMalPkceVerifier();
  late final WebViewController _controller;
  bool _completed = false;

  void _finishWithCode(String url) {
    if (_completed || !mounted) return;
    final code = extractMalAuthorizationCode(url);
    if (code == null) return;
    _completed = true;
    Navigator.of(context).pop(
      MalOAuthResult(code: code, codeVerifier: _verifier),
    );
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final decision = decideMalLoginNavigation(Uri.parse(request.url));
            switch (decision) {
              case MalLoginRedirectDecision.allow:
                return NavigationDecision.navigate;
              case MalLoginRedirectDecision.block:
                return NavigationDecision.prevent;
              case MalLoginRedirectDecision.complete:
                _finishWithCode(request.url);
                return NavigationDecision.prevent;
            }
          },
          onPageStarted: _finishWithCode,
        ),
      )
      ..loadRequest(
        buildMalAuthorizeUrl(
          codeVerifier: _verifier,
          clientId: widget.clientId,
        ),
      );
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
          title: const Text('Connect MyAnimeList'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
        body: WebViewWidget(controller: _controller),
      ),
    );
  }
}
