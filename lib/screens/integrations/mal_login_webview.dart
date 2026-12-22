/// In-app OAuth2 PKCE capture for MyAnimeList (zero client secret).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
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
  String _verifier = '';
  WebViewController? _controller;
  bool _completed = false;

  void _finishWithCode(String url) {
    if (_completed || !mounted) return;
    final code = extractMalAuthorizationCode(url);
    if (code == null) return;
    _completed = true;
    final resolvedVerifier = _verifier;
    unawaited(clearPendingMalPkceVerifier());
    Navigator.of(context).pop(
      MalOAuthResult(code: code, codeVerifier: resolvedVerifier),
    );
  }

  void _cancelLogin() {
    unawaited(clearPendingMalPkceVerifier());
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_initAuthSession());
  }

  Future<void> _initAuthSession() async {
    String verifier;
    if (widget.codeVerifier != null && widget.codeVerifier!.isNotEmpty) {
      verifier = widget.codeVerifier!;
    } else {
      verifier = await loadPendingMalPkceVerifier() ?? '';
      if (verifier.isEmpty) {
        verifier = generateMalPkceVerifier();
        await savePendingMalPkceVerifier(verifier);
      }
    }
    if (!mounted) return;
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setNavigationDelegate(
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
    );
    await controller.loadRequest(
      buildMalAuthorizeUrl(
        codeVerifier: verifier,
        clientId: widget.clientId,
      ),
    );
    setState(() {
      _verifier = verifier;
      _controller = controller;
    });
  }

  Future<void> _handlePopInvoked(bool didPop, Object? _) async {
    if (didPop) return;
    final controller = _controller;
    bool canBack = false;
    if (controller != null) {
      try {
        canBack = await controller.canGoBack();
      } catch (_) {
        canBack = false;
      }
    }
    if (!mounted) return;
    if (canBack && controller != null) {
      await controller.goBack();
      return;
    }
    _cancelLogin();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handlePopInvoked,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Connect MyAnimeList'),
          actions: [
            TextButton(
              onPressed: _cancelLogin,
              child: const Text('Cancel'),
            ),
          ],
        ),
        body: controller == null
            ? const Center(child: CircularProgressIndicator())
            : WebViewWidget(controller: controller),
      ),
    );
  }
}
