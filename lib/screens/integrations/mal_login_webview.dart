/// In-app OAuth2 PKCE capture for MyAnimeList (zero client secret).
///
/// Uses Koma's standard WebView chrome (matching [SeriesWebViewScreen]) for
/// direct MyAnimeList username/password sign-in, and hands off third-party
/// social logins (Google, Apple, Facebook, X, Discord) or manual browser
/// launches to Chrome Custom Tabs / the system browser because Google blocks
/// OAuth inside embedded Android WebViews (`403 disallowed_useragent`).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../services/deep_link_service.dart';
import '../../theme/app_theme.dart';
import '../../tracker/mal/mal_oauth.dart';
import '../../widgets/koma_expressive_progress.dart';

enum MalLoginRedirectDecision { allow, openInBrowser, block, complete }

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
  if (isMalExternalSsoUrl(url)) return MalLoginRedirectDecision.openInBrowser;
  if (isMalAuthHost(url)) return MalLoginRedirectDecision.allow;
  return MalLoginRedirectDecision.block;
}

class MalLoginWebview extends StatefulWidget {
  const MalLoginWebview({
    super.key,
    this.clientId,
    this.codeVerifier,
    @visibleForTesting this.launchBrowserUrl,
    @visibleForTesting this.deepLinkService,
  });

  final String? clientId;
  final String? codeVerifier;
  final Future<bool> Function(Uri url)? launchBrowserUrl;
  final DeepLinkService? deepLinkService;

  @override
  State<MalLoginWebview> createState() => _MalLoginWebviewState();
}

class _MalLoginWebviewState extends State<MalLoginWebview> {
  String _verifier = '';
  WebViewController? _controller;
  StreamSubscription<Uri>? _oauthSub;
  bool _completed = false;
  bool _appliedBgColor = false;
  bool _canGoBack = false;
  int _progress = 0;
  Uri _currentUrl = Uri.parse('https://myanimelist.net');

  DeepLinkService get _deepLinks =>
      widget.deepLinkService ?? DeepLinkService.instance;

  void _finishWithCode(String url) {
    if (_completed || !mounted) return;
    final code = extractMalAuthorizationCode(url);
    if (code == null) return;
    final resolvedVerifier = _verifier;
    if (resolvedVerifier.isEmpty) return;
    _completed = true;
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
    _oauthSub = _deepLinks.oauthCallbacks.listen((uri) {
      if (isMalOAuthRedirect(uri)) {
        _finishWithCode(uri.toString());
      }
    });
    unawaited(_initAuthSession());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_appliedBgColor && _controller != null) {
      _applyBackgroundColor();
    }
  }

  @override
  void dispose() {
    unawaited(_oauthSub?.cancel());
    super.dispose();
  }

  void _applyBackgroundColor() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    _appliedBgColor = true;
    final bg = Theme.of(context).colorScheme.surface;
    try {
      unawaited(controller.setBackgroundColor(bg));
    } catch (_) {
      // Platform/test stubs without background color support still render.
    }
  }

  Future<void> _initAuthSession() async {
    String verifier;
    if (widget.codeVerifier != null && widget.codeVerifier!.isNotEmpty) {
      verifier = widget.codeVerifier!;
      await savePendingMalPkceVerifier(verifier);
    } else {
      verifier = await loadPendingMalPkceVerifier() ?? '';
      if (verifier.isEmpty) {
        verifier = generateMalPkceVerifier();
        await savePendingMalPkceVerifier(verifier);
      }
    }
    if (!mounted) return;
    _verifier = verifier;

    // Check if an OAuth callback already arrived before the verifier loaded.
    final buffered = _deepLinks.consumeBufferedOAuthCallback(isMalOAuthRedirect);
    if (buffered != null) {
      _finishWithCode(buffered.toString());
      return;
    }

    final initialUrl = buildMalAuthorizeUrl(
      codeVerifier: verifier,
      clientId: widget.clientId,
    );
    _currentUrl = initialUrl;

    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    try {
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (!mounted) return;
            final isBoundary = progress == 0 || progress == 100;
            if (isBoundary || (progress - _progress).abs() >= 5) {
              setState(() => _progress = progress);
            }
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            if (isMalOAuthRedirect(uri)) {
              _finishWithCode(request.url);
              return NavigationDecision.prevent;
            }
            // Allow HTTPS subframes (e.g. reCAPTCHA on MAL's login form)
            // without hijacking the main login flow.
            if (!request.isMainFrame) {
              return uri.scheme == 'https'
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            }
            final decision = decideMalLoginNavigation(uri);
            switch (decision) {
              case MalLoginRedirectDecision.allow:
                return NavigationDecision.navigate;
              case MalLoginRedirectDecision.openInBrowser:
                unawaited(_openInBrowser(fromSsoRedirect: true));
                return NavigationDecision.prevent;
              case MalLoginRedirectDecision.block:
                return NavigationDecision.prevent;
              case MalLoginRedirectDecision.complete:
                _finishWithCode(request.url);
                return NavigationDecision.prevent;
            }
          },
          onPageStarted: (url) {
            _finishWithCode(url);
            _updateCurrentUrl(url);
            unawaited(_refreshNavState());
          },
          onPageFinished: (url) {
            _finishWithCode(url);
            _updateCurrentUrl(url);
            if (mounted && _progress != 100) {
              setState(() => _progress = 100);
            }
            unawaited(_refreshNavState());
          },
          onUrlChange: (change) {
            final changed = change.url;
            if (changed != null) {
              _finishWithCode(changed);
              _updateCurrentUrl(changed);
            }
            unawaited(_refreshNavState());
          },
        ),
      );
    } catch (_) {
      // Minimal platform/test stubs without a navigation delegate still render.
    }

    if (!mounted) return;
    setState(() {
      _controller = controller;
    });
    _applyBackgroundColor();
    await controller.loadRequest(initialUrl);
  }

  void _updateCurrentUrl(String raw) {
    final parsed = Uri.tryParse(raw);
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      return;
    }
    if (!mounted || parsed == _currentUrl) return;
    setState(() => _currentUrl = parsed);
  }

  Future<void> _refreshNavState() async {
    final controller = _controller;
    if (controller == null) return;
    bool canBack = false;
    try {
      canBack = await controller.canGoBack();
    } catch (_) {
      canBack = false;
    }
    if (!mounted) return;
    if (canBack != _canGoBack) {
      setState(() => _canGoBack = canBack);
    }
  }

  Future<void> _goBack() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      if (await controller.canGoBack()) {
        await controller.goBack();
      }
    } catch (_) {}
    await _refreshNavState();
  }

  Future<void> _reload() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.reload();
    } catch (_) {}
  }

  /// Launches the full MAL PKCE authorize URL in Chrome Custom Tabs (falling
  /// back to the external browser) so Google/social sign-in uses a real secure
  /// browser cookie jar and redirects back to Koma via `koma://mal`.
  Future<void> _openInBrowser({required bool fromSsoRedirect}) async {
    if (_verifier.isEmpty) {
      _verifier = generateMalPkceVerifier();
    }
    await savePendingMalPkceVerifier(_verifier);
    final authorizeUrl = buildMalAuthorizeUrl(
      codeVerifier: _verifier,
      clientId: widget.clientId,
    );
    bool launched = false;
    try {
      if (widget.launchBrowserUrl != null) {
        launched = await widget.launchBrowserUrl!(authorizeUrl);
      } else {
        launched = await launchUrl(
          authorizeUrl,
          mode: LaunchMode.inAppBrowserView,
          browserConfiguration: const BrowserConfiguration(showTitle: true),
        );
        if (!launched) {
          launched = await launchUrl(
            authorizeUrl,
            mode: LaunchMode.externalApplication,
          );
        }
      }
    } catch (_) {
      try {
        if (widget.launchBrowserUrl == null) {
          launched = await launchUrl(
            authorizeUrl,
            mode: LaunchMode.externalApplication,
          );
        }
      } catch (_) {
        launched = false;
      }
    }
    if (!mounted) return;
    if (!launched) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Could not open browser. Sign in with your MyAnimeList username instead.',
            ),
          ),
        );
    } else if (fromSsoRedirect) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Opened in browser so Google & social sign-in can complete.',
            ),
          ),
        );
    }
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
      await _refreshNavState();
      return;
    }
    _cancelLogin();
  }

  String _displayHost(Uri uri) {
    final host = uri.host;
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = _controller;
    final showProgress = _progress > 0 && _progress < 100;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handlePopInvoked,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: _cancelLogin,
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Connect MyAnimeList',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurface,
                ),
              ),
              if (_currentUrl.host.isNotEmpty) ...[
                const SizedBox(height: 1),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_currentUrl.scheme == 'https') ...[
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 11.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        _displayHost(_currentUrl),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: _canGoBack ? _goBack : null,
            ),
            IconButton(
              tooltip: 'Reload',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: controller == null ? null : () => unawaited(_reload()),
            ),
            IconButton(
              key: const ValueKey('mal_open_in_browser_button'),
              tooltip: 'Open in browser',
              icon: const Icon(Icons.open_in_browser_rounded),
              onPressed: () => unawaited(_openInBrowser(fromSsoRedirect: false)),
            ),
          ],
          bottom: showProgress
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2.5),
                  child: KomaLinearProgressIndicator(
                    value: _progress / 100,
                    wavy: false,
                    minHeight: 2.5,
                    showStopIndicator: false,
                  ),
                )
              : null,
        ),
        body: Column(
          children: [
            Container(
              key: const ValueKey('mal_sso_browser_banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              color: theme.colorScheme.surfaceContainerHighest,
              child: Row(
                children: [
                  Icon(
                    Icons.open_in_browser_rounded,
                    size: 16,
                    color: context.komaColors.textPrimary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Using Google or social login? Continue in browser.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('mal_sso_browser_button'),
                    onPressed: () =>
                        unawaited(_openInBrowser(fromSsoRedirect: false)),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('Open'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: controller == null
                  ? const Center(child: KomaCircularProgressIndicator())
                  : WebViewWidget(controller: controller),
            ),
          ],
        ),
      ),
    );
  }
}
