import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/glass/glass.dart';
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
  bool _canGoForward = false;
  bool _isCloudflareChallenge = false;
  bool _appliedBgColor = false;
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
            // Coalesce intermediate ticks so rapid progress events don't
            // rebuild the AppBar 30+ times per page load.
            final isBoundary = progress == 0 || progress == 100;
            if (isBoundary || (progress - _progress).abs() >= 5) {
              setState(() => _progress = progress);
            }
          },
          onPageStarted: (url) {
            _updateCurrentUrl(url);
            unawaited(_refreshNavState(checkTitle: false));
          },
          onPageFinished: (url) {
            _updateCurrentUrl(url);
            if (mounted && _progress != 100) {
              setState(() => _progress = 100);
            }
            unawaited(_refreshNavState(checkTitle: true));
          },
          onUrlChange: (change) {
            final changedUrl = change.url;
            if (changedUrl != null) {
              _updateCurrentUrl(changedUrl);
              final lower = changedUrl.toLowerCase();
              final looksCf = lower.contains('__cf_chl') ||
                  lower.contains('challenges.cloudflare.com');
              unawaited(_refreshNavState(checkTitle: looksCf));
            } else {
              unawaited(_refreshNavState(checkTitle: false));
            }
          },
        ),
      );
    } catch (_) {
      // Minimal platform/test stubs without a navigation delegate still render.
    }
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_appliedBgColor) {
      _appliedBgColor = true;
      final bg = Theme.of(context).colorScheme.surface;
      try {
        unawaited(_controller.setBackgroundColor(bg));
      } catch (_) {
        // Platform/test stubs without background color support still render.
      }
    }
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
    final lower = raw.toLowerCase();
    final isCf = lower.contains('__cf_chl') || lower.contains('challenges.cloudflare.com');
    if (!mounted) return;
    if (parsed != _currentUrl || isCf != _isCloudflareChallenge) {
      setState(() {
        _currentUrl = parsed;
        _isCloudflareChallenge = isCf;
      });
    }
  }

  Future<void> _refreshNavState({bool checkTitle = false}) async {
    bool canBack = false;
    bool canForward = false;
    bool isCf = _isCloudflareChallenge;
    try {
      canBack = await _controller.canGoBack();
    } catch (_) {
      canBack = false;
    }
    try {
      canForward = await _controller.canGoForward();
    } catch (_) {
      canForward = false;
    }
    if (checkTitle) {
      try {
        final pageTitle = (await _controller.getTitle())?.toLowerCase() ?? '';
        if (pageTitle.contains('just a moment') ||
            pageTitle.contains('attention required') ||
            pageTitle.contains('checking your browser')) {
          isCf = true;
        } else if (pageTitle.isNotEmpty) {
          final raw = _currentUrl.toString().toLowerCase();
          isCf = raw.contains('__cf_chl') ||
              raw.contains('challenges.cloudflare.com');
        }
      } catch (_) {}
    }
    if (!mounted ||
        (canBack == _canGoBack &&
            canForward == _canGoForward &&
            isCf == _isCloudflareChallenge)) {
      return;
    }
    setState(() {
      _canGoBack = canBack;
      _canGoForward = canForward;
      _isCloudflareChallenge = isCf;
    });
  }

  String _formatDisplayUrl(Uri uri) {
    if (uri.host.isEmpty) return '';
    final path = uri.path == '/' ? '' : uri.path;
    final query = uri.hasQuery ? '?${uri.query}' : '';
    return '${uri.host}$path$query';
  }

  Future<void> _copyCurrentUrl() async {
    final target = await _resolveCurrentUri();
    await Clipboard.setData(ClipboardData(text: target.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('URL copied to clipboard')),
      );
  }

  Future<void> _showUrlSheet() async {
    final target = await _resolveCurrentUri();
    if (!mounted) return;
    final colors = context.komaColors;
    await showKomaGlassSheet<void>(
      context: context,
      title: widget.title,
      subtitle: target.host.isNotEmpty ? target.host : null,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
              child: SelectableText(
                target.toString(),
                style: context.komaText.bodySmall.copyWith(
                  color: colors.textPrimary,
                  height: 1.4,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      unawaited(_copyCurrentUrl());
                    },
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text('Copy URL'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      unawaited(_openExternally());
                    },
                    icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                    label: const Text('Open'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _goForward() async {
    try {
      if (await _controller.canGoForward()) {
        await _controller.goForward();
      }
    } catch (_) {}
    await _refreshNavState();
  }

  Future<void> _shareCurrentUrl() async {
    final target = await _resolveCurrentUri();
    try {
      await SharePlus.instance.share(ShareParams(uri: target));
    } catch (_) {}
  }

  Future<void> _clearCookies() async {
    try {
      await WebViewCookieManager().clearCookies();
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Cleared WebView cookies')),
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
          titleSpacing: 0,
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: InkWell(
            key: const ValueKey('webview_url_header'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => unawaited(_showUrlSheet()),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.title,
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
                            _formatDisplayUrl(_currentUrl),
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
            ),
          ),
          actions: [
            IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: _canGoBack ? _goBack : null,
            ),
            IconButton(
              tooltip: 'Forward',
              icon: const Icon(Icons.arrow_forward_rounded),
              onPressed: _canGoForward ? _goForward : null,
            ),
            PopupMenuButton<String>(
              key: const ValueKey('webview_overflow_menu'),
              tooltip: 'More options',
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (value) {
                switch (value) {
                  case 'reload':
                    unawaited(_reload());
                  case 'copy':
                    unawaited(_copyCurrentUrl());
                  case 'share':
                    unawaited(_shareCurrentUrl());
                  case 'external':
                    unawaited(_openExternally());
                  case 'cookies':
                    unawaited(_clearCookies());
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'reload',
                  child: Row(
                    children: [
                      Icon(Icons.refresh_rounded, size: 18),
                      SizedBox(width: 12),
                      Text('Reload'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'copy',
                  child: Row(
                    children: [
                      Icon(Icons.copy_rounded, size: 18),
                      SizedBox(width: 12),
                      Text('Copy URL'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'share',
                  child: Row(
                    children: [
                      Icon(Icons.share_rounded, size: 18),
                      SizedBox(width: 12),
                      Text('Share URL'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'external',
                  child: Row(
                    children: [
                      Icon(Icons.open_in_browser_rounded, size: 18),
                      SizedBox(width: 12),
                      Text('Open in browser'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'cookies',
                  child: Row(
                    children: [
                      Icon(Icons.cookie_outlined, size: 18),
                      SizedBox(width: 12),
                      Text('Clear cookies'),
                    ],
                  ),
                ),
              ],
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
            if (_isCloudflareChallenge)
              Container(
                key: const ValueKey('webview_cf_banner'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                color: theme.colorScheme.surfaceContainerHighest,
                child: Row(
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      size: 16,
                      color: context.komaColors.textPrimary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Complete the Cloudflare check to continue.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(child: WebViewWidget(controller: _controller)),
          ],
        ),
      ),
    );
  }
}
