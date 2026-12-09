/// Tracker management UI: connection card, sync controls, import entry
/// point, and per-device sync preferences (spec section "UI States").
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/catalog_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/koma_image_caches.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../tracker/anilist/anilist_oauth.dart' show isAniListSecretConfigured;
import '../../tracker/sync/sync_engine.dart';
import '../../tracker/tracker_models.dart';
import '../../tracker/tracker_settings_store.dart';
import '../../widgets/form_notice.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/glass/koma_segmented_control.dart';
import '../../widgets/source_logo.dart';
import '../../widgets/tracker_badge.dart' show anilistLogoAsset;
import 'anilist_import_screen.dart';
import 'anilist_login_webview.dart';

class IntegrationsScreen extends StatelessWidget {
  const IntegrationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tracker = context.watch<TrackerProvider>();
    return Scaffold(
      appBar: AppBar(title: const Text('Integrations')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            _AniListCard(tracker: tracker),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: tracker.lastReport != null
                  ? Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _SyncSummaryCard(report: tracker.lastReport!),
                    )
                  : const SizedBox.shrink(),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: tracker.lastError != null
                  ? Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: FormNotice(
                        message: tracker.lastError!,
                        kind: NoticeKind.error,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 18),
            const _SyncSettingsGroup(),
          ],
        ),
      ),
    );
  }
}

enum _CardState { disconnected, connected, reconnectNeeded, error }

/// Primary & secondary card button styles: full-width friendly rounded
/// rectangles with balanced vertical rhythm. Font sizes stay theme-owned so
/// AnimatedDefaultTextStyle lerps cleanly.
ButtonStyle _primaryActionStyle(BuildContext context) => FilledButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );

ButtonStyle _secondaryActionStyle(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return OutlinedButton.styleFrom(
    minimumSize: const Size(0, 44),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    side: BorderSide(
      color: context.komaHairline(
        isDark
            ? Colors.white.withValues(alpha: 0.16)
            : Colors.black.withValues(alpha: 0.14),
      ),
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  );
}

ButtonStyle get _dangerTextStyle => TextButton.styleFrom(
      foregroundColor: AppColors.secondary,
      minimumSize: const Size(0, 40),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );

class _AniListCard extends StatelessWidget {
  const _AniListCard({required this.tracker});

  final TrackerProvider tracker;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final state = _stateOf(tracker);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: koma.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  anilistLogoAsset,
                  width: 40,
                  height: 40,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'AniList',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              _statusChip(context, state),
            ],
          ),
          const SizedBox(height: 14),
          ...switch (state) {
            _CardState.disconnected => [
                Text(
                  'Track your reading progress, statuses, and ratings on AniList.',
                  style: TextStyle(
                    color: koma.textMuted,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: _primaryActionStyle(context),
                    onPressed: () => _startOAuth(context),
                    child: const Text('Connect AniList'),
                  ),
                ),
              ],
            _CardState.connected => [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: koma.surfaceHigh,
                      backgroundImage: tracker.account!.avatarUrl.isEmpty
                          ? null
                          : KomaImageCaches.avatarImageProvider(
                              tracker.account!.avatarUrl,
                            ),
                      child: tracker.account!.avatarUrl.isEmpty
                          ? Icon(
                              Icons.person_rounded,
                              size: 20,
                              color: koma.textMuted,
                            )
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tracker.account!.username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _lastSyncLabel(tracker),
                            style: TextStyle(
                              color: koma.textMuted,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Divider(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.08),
                  ),
                  height: 1,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: _primaryActionStyle(context),
                        onPressed:
                            tracker.syncing ? null : () => tracker.syncNow(),
                        icon: tracker.syncing
                            ? const _SyncSpinner(radius: 8)
                            : const Icon(Icons.sync_rounded, size: 17),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            tracker.syncing ? 'Syncing...' : 'Sync Now',
                            maxLines: 1,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: _secondaryActionStyle(context),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const AniListImportScreen(),
                          ),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Import Manga', maxLines: 1),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    style: _dangerTextStyle,
                    onPressed: () => _confirmDisconnect(context),
                    icon: const Icon(Icons.link_off_rounded, size: 16),
                    label: const Text('Disconnect'),
                  ),
                ),
              ],
            _CardState.reconnectNeeded => [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: AppColors.warning,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Your AniList session expired. '
                          'Reconnect to resume syncing.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: _primaryActionStyle(context),
                    onPressed: () => _startOAuth(context),
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('Reconnect'),
                  ),
                ),
              ],
            _CardState.error => [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.secondary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: AppColors.secondary,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'The last sync failed. Check your connection '
                          'and try again.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: _primaryActionStyle(context),
                        onPressed:
                            tracker.syncing ? null : () => tracker.syncNow(),
                        icon: tracker.syncing
                            ? const _SyncSpinner(radius: 8)
                            : const Icon(Icons.sync_rounded, size: 17),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            tracker.syncing ? 'Syncing...' : 'Retry Sync',
                            maxLines: 1,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: _secondaryActionStyle(context),
                        onPressed: () => _startOAuth(context),
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Reconnect', maxLines: 1),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    style: _dangerTextStyle,
                    onPressed: () => _confirmDisconnect(context),
                    icon: const Icon(Icons.link_off_rounded, size: 16),
                    label: const Text('Disconnect'),
                  ),
                ),
              ],
          },
        ],
      ),
    );
  }

  _CardState _stateOf(TrackerProvider t) {
    final account = t.account;
    if (account == null) return _CardState.disconnected;
    return switch (account.connectionState) {
      TrackerConnectionState.reconnectNeeded => _CardState.reconnectNeeded,
      TrackerConnectionState.error => _CardState.error,
      TrackerConnectionState.connected => _CardState.connected,
    };
  }

  /// (color, label) per state - sanctioned palette accents only.
  (Color, String) _statusVisual(BuildContext context, _CardState state) =>
      switch (state) {
        _CardState.connected => (AppColors.success, 'Connected'),
        _CardState.reconnectNeeded => (AppColors.warning, 'Reconnect needed'),
        _CardState.error => (AppColors.secondary, 'Sync error'),
        _CardState.disconnected => (context.komaColors.textMuted, 'Off'),
      };

  Widget _statusChip(BuildContext context, _CardState state) {
    final (color, label) = _statusVisual(context, state);
    final koma = context.komaColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: koma.surfaceHigh,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: koma.textPrimary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  String _lastSyncLabel(TrackerProvider t) {
    final at = t.account?.lastSyncAt;
    if (at == null) return 'Never synced';
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return 'Last sync: just now';
    if (diff.inMinutes < 60) return 'Last sync: ${diff.inMinutes} min ago';
    if (diff.inHours < 24) return 'Last sync: ${diff.inHours}h ago';
    return 'Last sync: ${DateFormat.yMMMd().format(at)}';
  }

  Future<void> _startOAuth(BuildContext context) async {
    final tracker = context.read<TrackerProvider>();
    // AniList uses the authorization-code grant, which REQUIRES the
    // client secret at token exchange. A build compiled without the
    // dart-define can never complete the login, so report that BEFORE
    // the webview opens - silently running the login loop first teaches
    // users nothing about why it keeps bouncing.
    if (!isAniListSecretConfigured) {
      tracker.reportError('AniList OAuth is not configured in this build '
          '(missing client secret). Rebuild with '
          '--dart-define-from-file=anilist_secrets.json - see README, '
          'AniList Tracking.');
      return;
    }
    final token = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const AniListLoginWebview()),
    );
    if (token != null && token.isNotEmpty && context.mounted) {
      await tracker.completeConnect(token);
    }
  }

  Future<void> _confirmDisconnect(BuildContext context) async {
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Disconnect AniList?',
      content: Text(
        'Reading progress stops syncing. Imported titles stay in '
        'your library.',
        style: TextStyle(color: context.komaColors.textMuted, fontSize: 14),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            'Cancel',
            style: TextStyle(color: context.komaColors.textMuted),
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.secondary,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Disconnect'),
        ),
      ],
    );
    if (confirmed == true && context.mounted) {
      await context.read<TrackerProvider>().disconnect();
    }
  }
}

/// Post-sync outcome as one compact results card. Counts are the scan
/// target; labels stay muted, and a stat with title data opens its list.
class _SyncSummaryCard extends StatelessWidget {
  const _SyncSummaryCard({required this.report});

  final SyncReport report;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    // Detail rows read straight off the report; unmatched has no cached
    // title list so its rows derive from the entries themselves.
    final unmatchedTitles = [
      for (final e in report.unmatched)
        if (e.media.titleUserPreferred.isNotEmpty) e.media.titleUserPreferred,
    ];
    final stats = <_SyncStat>[
      _SyncStat(
        id: 'synced',
        label: 'Synced',
        count: report.syncedCount,
        color: AppColors.success,
        onTap: report.syncedTitles.isEmpty
            ? null
            : () => _showStatDetails(
                  context,
                  category: 'Synced',
                  icon: Icons.check_circle_rounded,
                  color: AppColors.success,
                  count: report.syncedCount,
                  titles: report.syncedTitles,
                ),
      ),
      _SyncStat(
        id: 'updated',
        label: 'Updated',
        count: report.updatedCount,
        color: colors.primary,
        onTap: report.updatedTitles.isEmpty
            ? null
            : () => _showStatDetails(
                  context,
                  category: 'Updated',
                  icon: Icons.trending_up_rounded,
                  color: colors.primary,
                  count: report.updatedCount,
                  titles: report.updatedTitles,
                ),
      ),
      if (report.unmatchedCount > 0)
        _SyncStat(
          id: 'unmatched',
          label: 'Unmatched',
          count: report.unmatchedCount,
          color: AppColors.warning,
          onTap: unmatchedTitles.isEmpty
              ? null
              : () => _showStatDetails(
                    context,
                    category: 'Unmatched',
                    icon: Icons.help_outline_rounded,
                    color: AppColors.warning,
                    count: report.unmatchedCount,
                    titles: unmatchedTitles,
                  ),
        ),
      if (report.orphanedCount > 0)
        _SyncStat(
          id: 'orphaned',
          label: 'Orphaned',
          count: report.orphanedCount,
          color: AppColors.danger,
          onTap: report.orphanedTitles.isEmpty
              ? null
              : () => _showStatDetails(
                    context,
                    category: 'Orphaned',
                    icon: Icons.link_off_rounded,
                    color: AppColors.danger,
                    count: report.orphanedCount,
                    titles: report.orphanedTitles,
                  ),
        ),
    ];
    final divider = context.komaHairline(
      Colors.white.withValues(alpha: 0.08),
    );
    final hasDetails = stats.any((stat) => stat.onTap != null);

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Sync results',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (hasDetails)
                  Flexible(
                    child: Text(
                      'Tap a number for titles',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 7),
            Row(
              children: [
                for (var i = 0; i < stats.length; i++) ...[
                  if (i > 0) Container(width: 1, height: 32, color: divider),
                  Expanded(child: _SyncStatCell(stat: stats[i])),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SyncStat {
  const _SyncStat({
    required this.id,
    required this.label,
    required this.count,
    required this.color,
    required this.onTap,
  });

  final String id;
  final String label;
  final int count;
  final Color color;

  /// Non-null only when the category carries title data; null keeps the
  /// cell purely informational (no ink, no semantics hint of action).
  final VoidCallback? onTap;
}

class _SyncStatCell extends StatelessWidget {
  const _SyncStatCell({required this.stat});

  final _SyncStat stat;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: stat.color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  '${stat.count}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            stat.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.textMuted,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: stat.onTap != null,
      label: '${stat.count} ${stat.label}',
      child: InkWell(
        key: Key('sync_stat_${stat.id}'),
        onTap: stat.onTap,
        borderRadius: BorderRadius.circular(10),
        child: content,
      ),
    );
  }
}

/// Bottom sheet listing which titles sit behind one summary stat. Styled
/// like the screen's source picker; scrolls when a library batch is long.
Future<void> _showStatDetails(
  BuildContext context, {
  required String category,
  required IconData icon,
  required Color color,
  required int count,
  required List<String> titles,
}) {
  return showKomaGlassSheet<void>(
    context: context,
    title: category,
    subtitle: '$count ${category.toLowerCase()} this sync',
    trailingAction: Icon(icon, size: 18, color: color),
    builder: (sheetContext) => LayoutBuilder(
      builder: (context, constraints) {
        const rowExtent = 56.0;
        final maxH =
            constraints.maxHeight.isFinite ? constraints.maxHeight : 420.0;
        final height = math.min(titles.length * rowExtent + 12.0, maxH);
        return SizedBox(
          height: height,
          child: ListView.builder(
            itemExtent: rowExtent,
            padding: const EdgeInsets.only(bottom: 12),
            itemCount: titles.length,
            itemBuilder: (_, index) => ListTile(
              title: Text(
                titles[index],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sheetContext.komaText.bodyStrong,
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// Per-device sync preferences. The settings store is NOT a
/// ChangeNotifier, so this group re-renders itself via [setState] after
/// every toggle while writing through the provider's live store instance.
class _SyncSettingsGroup extends StatefulWidget {
  const _SyncSettingsGroup();

  @override
  State<_SyncSettingsGroup> createState() => _SyncSettingsGroupState();
}

class _SyncSettingsGroupState extends State<_SyncSettingsGroup> {
  String _frequencyHint(TrackerSyncFrequency f) => switch (f) {
        TrackerSyncFrequency.manual => 'Only when you tap Sync Now',
        TrackerSyncFrequency.onAppOpen => 'Once each time the app opens',
        TrackerSyncFrequency.onAppOpenHourly =>
          'App open, then hourly while reading',
      };

  /// Spring-driven segmented selector matching Koma's theme-mode control.
  Widget _frequencySelector(TrackerSettingsStore settings) {
    return KomaSegmentedControl<TrackerSyncFrequency>(
      key: const Key('sync_frequency_selector'),
      height: 44,
      value: settings.frequency,
      onChanged: (f) => setState(() => settings.frequency = f),
      segments: const [
        KomaSegment(value: TrackerSyncFrequency.manual, label: 'Manual'),
        KomaSegment(value: TrackerSyncFrequency.onAppOpen, label: 'App open'),
        KomaSegment(
          value: TrackerSyncFrequency.onAppOpenHourly,
          label: 'Hourly',
        ),
      ],
    );
  }

  Widget _buildSwitchTile(
    BuildContext context, {
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final koma = context.komaColors;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        title,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: koma.textPrimary,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          color: koma.textMuted,
          fontSize: 11.5,
          height: 1.35,
        ),
      ),
      value: value,
      onChanged: onChanged,
    );
  }

  String _preferredSourceLabel(String id, List<ChapterSource> sources) =>
      id.isEmpty
          ? 'Follow primary source'
          : sources
                  .where((s) => s.id == id)
                  .map((s) => s.name)
                  .firstOrNull ??
              id;

  /// Scrollable bottom-sheet picker matching [PrimarySourceSheet], grouped into
  /// Koma Original Sources and Community Extensions so long extension lists
  /// scroll smoothly instead of overflowing.
  Future<void> _showSourcePicker(
    BuildContext context,
    TrackerSettingsStore settings,
    CatalogProvider catalog,
  ) async {
    final komaSources = catalog.komaSources;
    final extensionSources = catalog.extensionSources;
    final rows = <_PreferredSourceRow>[
      const _PreferredSourceRow.option(id: '', name: 'Follow primary source'),
      if (komaSources.isNotEmpty) ...[
        const _PreferredSourceRow.label('KOMA ORIGINAL SOURCES'),
        for (final s in komaSources)
          _PreferredSourceRow.option(id: s.id, name: s.name),
      ],
      if (extensionSources.isNotEmpty) ...[
        const _PreferredSourceRow.spacer(),
        const _PreferredSourceRow.label('COMMUNITY EXTENSIONS'),
        for (final s in extensionSources)
          _PreferredSourceRow.option(id: s.id, name: s.name),
      ],
    ];

    var estimatedHeight = 16.0;
    for (final row in rows) {
      estimatedHeight += row.estimatedHeight;
    }

    await showKomaGlassSheet<void>(
      context: context,
      title: 'Preferred source',
      subtitle: 'Tried first when importing from AniList. '
          'Other sources are offered as fallbacks.',
      isScrollControlled: true,
      builder: (sheetContext) => LayoutBuilder(
        builder: (ctx, constraints) {
          final maxH = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 420.0;
          return SizedBox(
            height: math.min(estimatedHeight, maxH),
            child: ListView.builder(
              key: const Key('integrations_preferred_source_list'),
              primary: false,
              padding: const EdgeInsets.only(bottom: 12),
              itemCount: rows.length,
              itemBuilder: (ctx, index) {
                final row = rows[index];
                return switch (row.kind) {
                  _PreferredSourceRowKind.label => Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                      child: Text(
                        row.name!,
                        style: ctx.komaText.eyebrow,
                      ),
                    ),
                  _PreferredSourceRowKind.spacer => const SizedBox(height: 10),
                  _PreferredSourceRowKind.option => ListTile(
                      leading: row.id!.isEmpty
                          ? Icon(
                              Icons.auto_awesome_rounded,
                              size: 20,
                              color: ctx.komaColors.textMuted,
                            )
                          : SourceLogo(sourceId: row.id!, size: 22),
                      title: Text(
                        row.name!,
                        style: ctx.komaText.bodyStrong,
                      ),
                      trailing: settings.preferredSourceId == row.id
                          ? Icon(
                              Icons.check_circle_rounded,
                              size: 20,
                              color: ctx.komaColors.primary,
                            )
                          : null,
                      onTap: () {
                        setState(() => settings.preferredSourceId = row.id!);
                        Navigator.of(sheetContext).pop();
                      },
                    ),
                };
              },
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    // Reads/writes go through the LIVE store shared with the engine -
    // building a separate instance would orphan every preference change.
    final settings = context.read<TrackerProvider>().settings;
    final catalog = context.watch<CatalogProvider>();
    final sources = catalog.orderedSources;
    final dividerColor = context.komaHairline(
      Colors.white.withValues(alpha: 0.08),
    );

    // A Material (not a bare decorated Container) so the embedded
    // SwitchListTiles keep visible ink against the card surface.
    return Material(
      color: koma.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Sync settings',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            _buildSwitchTile(
              context,
              title: 'Automatically sync reading progress',
              subtitle: 'Push completed chapters to AniList as you read',
              value: settings.autoSyncProgress,
              onChanged: (v) => setState(() => settings.autoSyncProgress = v),
            ),
            _buildSwitchTile(
              context,
              title: 'Automatically import new AniList manga',
              subtitle: 'Auto-add unmatched AniList titles during sync',
              value: settings.autoImportNew,
              onChanged: (v) => setState(() => settings.autoImportNew = v),
            ),
            _buildSwitchTile(
              context,
              title: 'Sync manga status',
              subtitle: 'Keep Reading, Completed, and other statuses in sync',
              value: settings.syncStatus,
              onChanged: (v) => setState(() => settings.syncStatus = v),
            ),
            _buildSwitchTile(
              context,
              title: 'Sync ratings',
              subtitle: 'Sync your 0–10 scores between Title Details and AniList',
              value: settings.syncRatings,
              onChanged: (v) => setState(() => settings.syncRatings = v),
            ),
            ListenableBuilder(
              listenable: MangaMetadataService.instance,
              builder: (context, _) => _buildSwitchTile(
                context,
                title: 'Use AniList metadata',
                subtitle:
                    'Enhance titles, covers, and synopses using AniList',
                value: MangaMetadataService.instance.useAniListMetadata,
                onChanged: (v) =>
                    MangaMetadataService.instance.setUseAniListMetadata(v),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: koma.surfaceHigh.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: koma.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Only titles saved to your library are tracked on AniList. '
                      'Reading without saving keeps a local resume point only.',
                      style: TextStyle(
                        color: koma.textMuted,
                        fontSize: 11.5,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Sync frequency',
              style: TextStyle(
                color: koma.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            _frequencySelector(settings),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              layoutBuilder: (currentChild, previousChildren) => Stack(
                alignment: Alignment.centerLeft,
                children: [
                  ...previousChildren,
                  ?currentChild,
                ],
              ),
              child: SizedBox(
                key: ValueKey(settings.frequency),
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _frequencyHint(settings.frequency),
                    style: TextStyle(color: koma.textMuted, fontSize: 11.5),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _showSourcePicker(context, settings, catalog),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: koma.surfaceHigh,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: dividerColor),
                ),
                child: Row(
                  children: [
                    if (settings.preferredSourceId.isEmpty)
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 20,
                        color: koma.textMuted,
                      )
                    else
                      SourceLogo(
                        sourceId: settings.preferredSourceId,
                        size: 22,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Preferred source',
                            style: TextStyle(
                              color: koma.textMuted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _preferredSourceLabel(
                              settings.preferredSourceId,
                              sources,
                            ),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: koma.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _PreferredSourceRowKind { label, option, spacer }

class _PreferredSourceRow {
  const _PreferredSourceRow.label(this.name)
      : kind = _PreferredSourceRowKind.label,
        id = null;

  const _PreferredSourceRow.option({required this.id, required this.name})
      : kind = _PreferredSourceRowKind.option;

  const _PreferredSourceRow.spacer()
      : kind = _PreferredSourceRowKind.spacer,
        id = null,
        name = null;

  final _PreferredSourceRowKind kind;
  final String? id;
  final String? name;

  double get estimatedHeight => switch (kind) {
        _PreferredSourceRowKind.label => 30.0,
        _PreferredSourceRowKind.option => 56.0,
        _PreferredSourceRowKind.spacer => 10.0,
      };
}

/// Spinning sync arrow - a looping rotation animation that must be
/// disposed with its state.
class _SyncSpinner extends StatefulWidget {
  const _SyncSpinner({required this.radius});

  final double radius;

  @override
  State<_SyncSpinner> createState() => _SyncSpinnerState();
}

class _SyncSpinnerState extends State<_SyncSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _spin,
      child: Icon(Icons.sync_rounded, size: widget.radius * 2),
    );
  }
}
