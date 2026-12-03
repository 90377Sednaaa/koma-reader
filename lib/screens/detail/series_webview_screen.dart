import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../widgets/koma_expressive_progress.dart';

/// In-app view of a series page on its source's site - the escape hatch
/// when a scraper's markup drifts or a CDN misbehaves. Supports in-page
/// back navigation (system back returns to the previous webpage before
/// exiting), reload, and opening the current page in an external browser.
///
/// It is also the visible fallback for a Cloudflare challenge the hidden
/// solver could not clear (a Turnstile checkbox needs a human). [userAgent]
/// must be the UA the source's own requests carry: `cf_clearance` is bound to
/// UA + IP, so browsing with the WebView's default UA would mint a cookie the
/// retried OkHttp/Dart requests cannot use.
class SeriesWebViewScreen extends StatefulWidget {
  const SeriesWebViewScreen({
    super.key,
    required this.title,
    required this.url,
    this.userAgent,
    @visibleForTesting this.launchExternalUrl,
  });

  final String title;
  final Uri url;
  final String? userAgent;
  final Future<bool> Function(Uri url)? launchExternalUrl;

  @override
  State<SeriesWebViewScreen> createState() => _SeriesWebViewScreenState();
}

class _SeriesWebViewScreenState extends State<SeriesWebViewScreen> {
  late final WebViewController _controller;
  bool _canGoBack = false;
  int _progress = 0;
  late Uri _currentUrl = widget.url;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    try {
      _controller.setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (!mounted) return;
            setState(() => _progress = progress);
          },
          onPageStarted: (url) {
            _updateCurrentUrl(url);
            unawaited(_refreshNavState());
          },
          onPageFinished: (url) {
            _updateCurrentUrl(url);
            if (mounted && _progress != 100) {
              setState(() => _progress = 100);
            }
            unawaited(_refreshNavState());
          },
          onUrlChange: (change) {
            if (change.url != null) {
              _updateCurrentUrl(change.url!);
            }
            unawaited(_refreshNavState());
          },
        ),
      );
    } catch (_) {
      // Minimal platform/test stubs without a navigation delegate still render.
    }
    unawaited(_load());
  }

  Future<void> _load() async {
    final ua = widget.userAgent;
    if (ua != null && ua.trim().isNotEmpty) {
      // Must land BEFORE the first request: Cloudflare reads the UA when it
      // issues the challenge, and the clearance is bound to it.
      try {
        await _controller.setUserAgent(ua.trim());
      } catch (_) {
        // A platform without user-agent control still renders the page.
      }
    }
    await _controller.loadRequest(widget.url);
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
    bool canBack = false;
    try {
      canBack = await _controller.canGoBack();
    } catch (_) {
      canBack = false;
    }
    if (!mounted || canBack == _canGoBack) return;
    setState(() => _canGoBack = canBack);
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
      await _refreshNavState();
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _goBack() async {
    try {
      if (await _controller.canGoBack()) {
        await _controller.goBack();
      }
    } catch (_) {
      // Ignore on stubs/platforms without history support.
    }
    await _refreshNavState();
  }

  Future<void> _reload() async {
    try {
      await _controller.reload();
    } catch (_) {
      // Ignore on stubs/platforms without reload support.
    }
  }

  Future<Uri> _resolveCurrentUri() async {
    try {
      final raw = await _controller.currentUrl();
      if (raw != null) {
        final parsed = Uri.tryParse(raw);
        if (parsed != null &&
            (parsed.scheme == 'http' || parsed.scheme == 'https') &&
            parsed.host.isNotEmpty) {
          return parsed;
        }
      }
    } catch (_) {
      // Fall back to the last known URL below.
    }
    return _currentUrl;
  }

  Future<void> _openExternally() async {
    final target = await _resolveCurrentUri();
    bool launched = false;
    try {
      final launcher = widget.launchExternalUrl;
      if (launcher != null) {
        launched = await launcher(target);
      } else {
        launched = await launchUrl(
          target,
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (_) {
      launched = false;
    }
    if (!launched && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Could not open in browser.')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showProgress = _progress > 0 && _progress < 100;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handlePopInvoked,
      child: Scaffold(
        // Plain themed AppBar, matching Manga Preferences / Integrations.
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (_currentUrl.host.isNotEmpty)
                Text(
                  _currentUrl.host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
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
              onPressed: _reload,
            ),
            IconButton(
              tooltip: 'Open in browser',
              icon: const Icon(Icons.open_in_browser_rounded),
              onPressed: _openExternally,
            ),
          ],
          bottom: showProgress
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(3),
                  child: KomaLinearProgressIndicator(
                    value: _progress / 100,
                    wavy: false,
                    minHeight: 3,
                    showStopIndicator: false,
                  ),
                )
              : null,
        ),
        body: WebViewWidget(controller: _controller),
      ),
    );
  }
}
