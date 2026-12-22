import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app_keys.dart';
import '../screens/extensions/extensions_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/glass/koma_glass_dialog.dart';
import 'mihon/mihon_extension_service.dart';
import 'mihon/mihon_repo_url.dart';

/// What a repository link should do, decided without touching any UI.
enum RepoLinkAction { invalid, duplicate, add }

/// The result of validating one repository link against the configured list.
class RepoLinkDecision {
  const RepoLinkDecision(this.action, {this.url, this.host});

  final RepoLinkAction action;

  /// Canonical URL, set only when [action] is [RepoLinkAction.add].
  final String? url;

  /// Host to show in the confirmation dialog.
  final String? host;
}

/// Decides what to do with [raw] given the already-configured [existing]
/// repositories.
///
/// Pure on purpose: the dialog and navigation are the untestable part, so the
/// rules - scheme validation, trailing-slash normalization, duplicate
/// detection - live here where a unit test can reach them.
RepoLinkDecision decideRepoLink({
  required String raw,
  required Iterable<String> existing,
}) {
  final normalized = normalizeRepoUrl(raw);
  if (normalized == null) {
    return const RepoLinkDecision(RepoLinkAction.invalid);
  }
  // Compare normalized-to-normalized: a repository added from the manual
  // field as `.../index.pb/` must still block a link to `.../index.pb`.
  for (final repo in existing) {
    if (normalizeRepoUrl(repo) == normalized) {
      return const RepoLinkDecision(RepoLinkAction.duplicate);
    }
  }
  return RepoLinkDecision(
    RepoLinkAction.add,
    url: normalized,
    host: Uri.parse(normalized).host,
  );
}

/// Receives `tachiyomi://add-repo?url=...` / `mihon://add-repo?url=...`
/// links from the Android host and turns them into a confirmed repository.
///
/// The host resolves the intent; this side owns the trust decision. Nothing is
/// added without an explicit confirmation, because a repository URL is a
/// standing instruction to fetch and run third-party extension APKs.
class DeepLinkService {
  DeepLinkService({
    MethodChannel? channel,
    MihonExtensionService? extensions,
  })  : _channel = channel ?? _defaultChannel,
        _extensionsOverride = extensions;

  static const MethodChannel _defaultChannel = MethodChannel('koma/deep_links');

  /// Shared instance. Mutable so tests can inject a fake channel.
  static DeepLinkService instance = DeepLinkService();

  final MethodChannel _channel;
  final MihonExtensionService? _extensionsOverride;

  bool _initialised = false;
  final List<String> _pendingUrls = [];
  String? _activeKey;
  bool _draining = false;

  MihonExtensionService get _extensions =>
      _extensionsOverride ?? MihonExtensionService.instance;

  /// Registers the channel and drains a link that cold-started the app.
  ///
  /// Idempotent: the shell can rebuild freely without re-opening the dialog
  /// for a link that was already handled.
  Future<void> init() async {
    if (_initialised) return;
    _initialised = true;
    _channel.setMethodCallHandler(_onCall);
    try {
      final pending =
          await _channel.invokeMethod<String>('consumeInitialAddRepo');
      if (pending != null && pending.trim().isNotEmpty) {
        await handleAddRepoUrl(pending);
      }
    } catch (_) {
      // A host that predates this channel simply has no pending link.
    }
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'onAddRepo') return;
    final url = call.arguments;
    if (url is String && url.trim().isNotEmpty) {
      await handleAddRepoUrl(url);
    }
  }

  /// Validates [raw], confirms with the user, and adds the repository.
  ///
  /// Serialized through a queue so rapid or overlapping deep links never stack
  /// confirmation dialogs on top of one another.
  Future<void> handleAddRepoUrl(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    final key = normalizeRepoUrl(trimmed) ?? trimmed;
    final alreadyPending = _activeKey == key ||
        _pendingUrls.any((queued) => (normalizeRepoUrl(queued) ?? queued) == key);
    if (!alreadyPending) {
      _pendingUrls.add(trimmed);
    }
    if (_draining) return;
    _draining = true;
    try {
      while (_pendingUrls.isNotEmpty) {
        final next = _pendingUrls.removeAt(0);
        _activeKey = normalizeRepoUrl(next) ?? next;
        try {
          await _processAddRepoUrl(next);
        } finally {
          _activeKey = null;
        }
      }
    } finally {
      _draining = false;
    }
  }

  Future<void> _processAddRepoUrl(String raw) async {
    // Wait for persisted repositories to load before duplicate detection or
    // writing back; otherwise a cold-start link when Local is the primary
    // source could see an empty list and overwrite saved repositories.
    await _extensions.initialize();

    final context = rootNavigatorKey.currentContext;
    // No UI host yet (very early cold start): dropping the link is better
    // than crashing. The user can still add the repository by hand.
    if (context == null || !context.mounted) return;

    final decision = decideRepoLink(
      raw: raw,
      existing: _extensions.repositories,
    );
    if (decision.action == RepoLinkAction.invalid) {
      _showMessage(context, 'That link is not a valid extension repository.');
      return;
    }
    if (decision.action == RepoLinkAction.duplicate) {
      _showMessage(context, 'That repository is already added.');
      return;
    }
    await _confirmAndAdd(context, decision);
  }

  Future<void> _confirmAndAdd(
    BuildContext context,
    RepoLinkDecision decision,
  ) async {
    final url = decision.url!;
    final host = decision.host ?? url;
    final colors = context.komaColors;

    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Add extension repository?',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              host,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              url,
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Text(
              'Repositories supply executable extension APKs that run inside '
              'Koma. Only add one you trust.',
              style: TextStyle(color: colors.textMuted, fontSize: 13.5),
            ),
            if (!looksLikeRepoIndex(url)) ...[
              const SizedBox(height: 10),
              Text(
                'This link does not name an index file (.pb or .json), so it may '
                'not be a repository at all.',
                style: TextStyle(
                  color: colors.textMuted.withValues(alpha: 0.85),
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
          child: Text(
            'Cancel',
            style: TextStyle(color: colors.textMuted),
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(true),
          child: const Text('Add'),
        ),
      ],
    );

    if (confirmed != true) return;

    final added = await _extensions.addRepository(url);
    if (!context.mounted) return;
    if (!added) {
      _showMessage(context, 'That repository is already added.');
      return;
    }
    // Discover is where the new repository's extensions appear, so land the
    // reader on the tab that shows the result of what they just confirmed.
    // Unawaited so subsequent deep links arriving while ExtensionsScreen is
    // open are not blocked behind popping the route.
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ExtensionsScreen(
            initialTab: 1,
            service: _extensionsOverride,
          ),
        ),
      ),
    );
  }

  void _showMessage(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}
