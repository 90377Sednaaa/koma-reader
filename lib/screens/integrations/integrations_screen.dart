/// Tracker management UI: equal first-class cards per tracker (AniList,
/// MyAnimeList, Kitsu, MangaUpdates) with per-tracker sync, import, and
/// profile-identity selection, plus Sync All, sync preferences, and discovery
/// source settings.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/catalog_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/koma_image_caches.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/metadata/suggestions_preferences.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../tracker/sync/sync_engine.dart';
import '../../tracker/tracker_connect_flow.dart';
import '../../tracker/tracker_models.dart';
import '../../tracker/tracker_service_id.dart';
import '../../tracker/tracker_settings_store.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/form_notice.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/glass/koma_segmented_control.dart';
import '../../widgets/koma_toast.dart';
import '../../widgets/source_logo.dart';
import '../../widgets/suggestion_sources_sheet.dart';
import '../../widgets/tracker_badge.dart' show TrackerLogo;
import 'anilist_import_screen.dart';

class IntegrationsScreen extends StatelessWidget {
  const IntegrationsScreen({
    super.key,
    @visibleForTesting this.isAniListConfiguredOverride,
    @visibleForTesting this.isMalConfiguredOverride,
  });

  final bool? isAniListConfiguredOverride;
  final bool? isMalConfiguredOverride;

  @override
  Widget build(BuildContext context) {
    final tracker = context.watch<TrackerProvider>();
    final koma = context.komaColors;

    final activeServices = <TrackerServiceId>[];
    final availableServices = <TrackerServiceId>[];
    for (final service in TrackerServiceId.values) {
      if (tracker.accountFor(service) != null) {
        activeServices.add(service);
      } else {
        availableServices.add(service);
      }
    }

    final connectedCount = tracker.connectedTrackers.length;
    final showGlobalError = tracker.lastError != null &&
        !TrackerServiceId.values
            .any((s) => tracker.errorFor(s) == tracker.lastError);

    // If a test injects a canned lastReport while AniList is disconnected,
    // surface it smoothly right below the tracker cards.
    final orphanReport =
        tracker.accountFor(TrackerServiceId.anilist) == null
            ? tracker.reportFor(TrackerServiceId.anilist)
            : null;

    return Scaffold(
      backgroundColor: koma.background,
      body: KomaFrostedPageLayout(
        topBar: AppTopBar(
          title: 'Integrations',
          plainBack: true,
          actions: [
            if (connectedCount >= 2)
              _SyncAllTopAction(
                syncing: tracker.syncing,
                onPressed: tracker.syncing ? null : () => tracker.syncNow(),
              ),
          ],
        ),
        bodyBuilder: (context, topInset) => ListView(
          clipBehavior: Clip.none,
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            16,
            topInset + 8,
            16,
            MediaQuery.paddingOf(context).bottom + 36,
          ),
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: showGlobalError
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: FormNotice(
                        message: tracker.lastError!,
                        kind: NoticeKind.error,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (activeServices.isNotEmpty) ...[
              for (var i = 0; i < activeServices.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                _TrackerCard(
                  service: activeServices[i],
                  tracker: tracker,
                  isAniListConfiguredOverride: isAniListConfiguredOverride,
                  isMalConfiguredOverride: isMalConfiguredOverride,
                ),
              ],
            ] else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 14),
                child: Text(
                  'Connect one or more trackers to sync reading '
                  'progress, statuses, and ratings across devices.',
                  style: TextStyle(
                    color: koma.textMuted,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
              ),
            ],
            if (orphanReport != null) ...[
              const SizedBox(height: 12),
              _StandaloneSyncSummaryCard(report: orphanReport),
            ],
            if (availableServices.isNotEmpty) ...[
              if (activeServices.isNotEmpty) ...[
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 10),
                  child: Text(
                    'Available trackers',
                    style: TextStyle(
                      color: koma.textMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              for (var i = 0; i < availableServices.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _TrackerCard(
                  service: availableServices[i],
                  tracker: tracker,
                  isAniListConfiguredOverride: isAniListConfiguredOverride,
                  isMalConfiguredOverride: isMalConfiguredOverride,
                ),
              ],
            ],
            const SizedBox(height: 22),
            const _SyncSettingsGroup(),
            const SizedBox(height: 16),
            const _DiscoverySettingsCard(),
          ],
        ),
      ),
    );
  }
}

class _SyncAllTopAction extends StatelessWidget {
  const _SyncAllTopAction({
    required this.syncing,
    required this.onPressed,
  });

  final bool syncing;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    return FilledButton.tonalIcon(
      key: const Key('sync_all_trackers_button'),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        backgroundColor: koma.surfaceHigh,
        foregroundColor: koma.textPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      onPressed: onPressed,
      icon: syncing
          ? const _SyncSpinner(radius: 7.5)
          : const _SyncIcon(size: 16),
      label: Text(
        syncing ? 'Syncing…' : 'Sync all',
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );
  }
}

enum _CardState { disconnected, connected, reconnectNeeded, error }

ButtonStyle _primaryActionStyle(BuildContext context) => FilledButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );

ButtonStyle _secondaryActionStyle(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return OutlinedButton.styleFrom(
    minimumSize: const Size(0, 44),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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

class _TrackerCard extends StatelessWidget {
  const _TrackerCard({
    required this.service,
    required this.tracker,
    this.isAniListConfiguredOverride,
    this.isMalConfiguredOverride,
  });

  final TrackerServiceId service;
  final TrackerProvider tracker;
  final bool? isAniListConfiguredOverride;
  final bool? isMalConfiguredOverride;

  _CardState _stateOf(TrackerAccount? account) {
    if (account == null) return _CardState.disconnected;
    return switch (account.connectionState) {
      TrackerConnectionState.reconnectNeeded => _CardState.reconnectNeeded,
      TrackerConnectionState.error => _CardState.error,
      TrackerConnectionState.connected => _CardState.connected,
    };
  }

  String _disconnectedDescription(TrackerServiceId service) =>
      switch (service) {
        TrackerServiceId.anilist => 'Progress, statuses & ratings',
        TrackerServiceId.mal => 'Two-way list sync & import',
        TrackerServiceId.kitsu => 'Two-way list sync & import',
        TrackerServiceId.mangaupdates => 'Reading lists & chapter sync',
      };

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final account = tracker.accountFor(service);
    final state = _stateOf(account);
    final dividerColor = context.komaHairline(
      Colors.white.withValues(alpha: 0.08),
    );

    if (state == _CardState.disconnected) {
      return Material(
        key: Key('tracker_card_${service.id}'),
        color: koma.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: dividerColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              TrackerLogo(service: service, size: 40, borderRadius: 10),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      service.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _disconnectedDescription(service),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: koma.textMuted,
                        fontSize: 12.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                key: Key('connect_tracker_${service.id}'),
                style: _secondaryActionStyle(context).copyWith(
                  minimumSize: const WidgetStatePropertyAll(Size(88, 44)),
                ),
                onPressed: () => _startConnect(context),
                child: const Text('Connect'),
              ),
            ],
          ),
        ),
      );
    }

    final isSyncing = tracker.isSyncing(service);
    final pushProgress = tracker.libraryPushProgressFor(service);
    final isPushing = pushProgress != null;
    final unlinkedCount = tracker.unlinkedLibraryCount(service);
    final mappedCount = tracker.mappedCountFor(service);
    final report = tracker.reportFor(service);
    final serviceError = tracker.errorFor(service);
    final isProfileDisplay = tracker.effectiveProfileTracker == service;
    final showProfileBadge =
        state == _CardState.connected && isProfileDisplay;
    final showInlinePushPrompt = state == _CardState.connected &&
        !isPushing &&
        mappedCount == 0 &&
        unlinkedCount > 0;

    return Material(
      key: Key('tracker_card_${service.id}'),
      color: koma.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header row: logo, tracker name (+ Profile badge), status chip, overflow menu
            Row(
              children: [
                TrackerLogo(service: service, size: 38, borderRadius: 10),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        service.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (showProfileBadge) ...[
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.person_outline_rounded,
                              size: 12,
                              color: koma.textMuted,
                            ),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                'Shown on Profile',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: koma.textMuted,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (state != _CardState.connected) ...[
                  const SizedBox(width: 8),
                  _statusChip(context, state),
                ],
                const SizedBox(width: 2),
                _CardOverflowMenu(
                  service: service,
                  username: account?.username ?? '',
                  isConnected: state == _CardState.connected,
                  isProfileDisplay: isProfileDisplay,
                  unlinkedCount: unlinkedCount,
                  isPushing: isPushing,
                  onSetProfileDisplay: () {
                    tracker.setProfileDisplayTracker(service.id);
                    showKomaToast(
                      context,
                      message:
                          'Showing ${service.displayName} on Profile',
                      icon: Icons.person_outline_rounded,
                    );
                  },
                  onPushLibrary: () => _confirmPushLibrary(
                    context,
                    unlinkedCount: unlinkedCount,
                  ),
                  onDisconnect: () => _confirmDisconnect(context),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Identity & last-sync row
            Row(
              children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: koma.surfaceHigh,
                  backgroundImage: account!.avatarUrl.isEmpty
                      ? null
                      : KomaImageCaches.avatarImageProvider(
                          account.avatarUrl,
                        ),
                  child: account.avatarUrl.isEmpty
                      ? Icon(
                          Icons.person_rounded,
                          size: 19,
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
                        account.username.isNotEmpty
                            ? account.username
                            : service.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: koma.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _lastSyncLabel(account),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
            ...switch (state) {
              _CardState.connected => [
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: Key('sync_tracker_${service.id}'),
                          style: _primaryActionStyle(context),
                          onPressed: (isSyncing || isPushing)
                              ? null
                              : () => tracker.syncService(service),
                          icon: isSyncing
                              ? const _SyncSpinner(radius: 8)
                              : const _SyncIcon(size: 17),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              isSyncing ? 'Syncing...' : 'Sync Now',
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: Key('import_tracker_${service.id}'),
                          style: _secondaryActionStyle(context),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  AniListImportScreen(service: service),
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
                ],
              _CardState.reconnectNeeded => [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: AppColors.warning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Your ${service.displayName} session expired. '
                            'Reconnect to resume syncing.',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: Key('connect_tracker_${service.id}'),
                      style: _primaryActionStyle(context),
                      onPressed: () => _startConnect(context),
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
                      color: AppColors.danger.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 18,
                          color: AppColors.danger,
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
                          key: Key('sync_tracker_${service.id}'),
                          style: _primaryActionStyle(context),
                          onPressed: isSyncing
                              ? null
                              : () => tracker.syncService(service),
                          icon: isSyncing
                              ? const _SyncSpinner(radius: 8)
                              : const _SyncIcon(size: 17),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              isSyncing ? 'Syncing...' : 'Retry Sync',
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: Key('connect_tracker_${service.id}'),
                          style: _secondaryActionStyle(context),
                          onPressed: () => _startConnect(context),
                          icon: const Icon(Icons.refresh_rounded, size: 17),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Reconnect', maxLines: 1),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              _CardState.disconnected => const <Widget>[],
            },
            // Inline bulk library-push progress or prompt for freshly connected
            // trackers with 0 linked titles.
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: isPushing
                  ? Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _LibraryPushProgressStrip(
                        service: service,
                        progress: pushProgress,
                        onCancel: () => tracker.cancelLibraryPush(service),
                      ),
                    )
                  : showInlinePushPrompt
                      ? Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: _LibraryPushPromptRow(
                            service: service,
                            unlinkedCount: unlinkedCount,
                            onTap: () => _confirmPushLibrary(
                              context,
                              unlinkedCount: unlinkedCount,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
            ),
            // Inline per-tracker error notice (non-nested)
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: serviceError != null
                  ? Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: FormNotice(
                        message: serviceError,
                        kind: NoticeKind.error,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            // Inline per-tracker sync results (separated by hairline, no nested card)
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: report != null
                  ? Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Divider(height: 1, color: dividerColor),
                          const SizedBox(height: 10),
                          _SyncResultsSection(
                            service: service,
                            report: report,
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  (Color, String) _statusVisual(BuildContext context, _CardState state) =>
      switch (state) {
        _CardState.connected => (AppColors.success, 'Connected'),
        _CardState.reconnectNeeded => (AppColors.warning, 'Reconnect'),
        _CardState.error => (AppColors.danger, 'Sync error'),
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

  String _lastSyncLabel(TrackerAccount account) {
    final at = account.lastSyncAt;
    if (at == null) return 'Never synced';
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return 'Last sync: just now';
    if (diff.inMinutes < 60) return 'Last sync: ${diff.inMinutes} min ago';
    if (diff.inHours < 24) return 'Last sync: ${diff.inHours}h ago';
    return 'Last sync: ${DateFormat.yMMMd().format(at)}';
  }

  Future<void> _startConnect(BuildContext context) async {
    await startTrackerConnectFlow(
      context,
      service,
      isAniListConfiguredOverride: isAniListConfiguredOverride,
      isMalConfiguredOverride: isMalConfiguredOverride,
    );
  }

  Future<void> _confirmPushLibrary(
    BuildContext context, {
    required int unlinkedCount,
  }) async {
    if (unlinkedCount <= 0) return;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Push library to ${service.displayName}?',
      content: Text(
        'Automatically match and link $unlinkedCount unlinked '
        '${unlinkedCount == 1 ? 'title' : 'titles'} from your Koma library to '
        '${service.displayName}, pushing your reading progress, statuses, and ratings.',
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
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Push All'),
        ),
      ],
    );
    if (confirmed != true || !context.mounted) return;
    final result =
        await context.read<TrackerProvider>().syncLibraryToTracker(service);
    if (!context.mounted) return;
    final verb = result.cancelled ? 'Paused' : 'Done';
    final msg = result.linked > 0
        ? '$verb: linked ${result.linked} of ${result.total} on ${service.displayName}'
        : '$verb: no matching titles found on ${service.displayName}';
    showKomaToast(
      context,
      message: msg,
      icon: result.linked > 0
          ? Icons.check_circle_outline_rounded
          : Icons.info_outline_rounded,
    );
  }

  Future<void> _confirmDisconnect(BuildContext context) async {
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Disconnect ${service.displayName}?',
      content: Text(
        'Reading progress stops syncing to ${service.displayName}. '
        'Imported titles stay in your library.',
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
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Disconnect'),
        ),
      ],
    );
    if (confirmed == true && context.mounted) {
      await context.read<TrackerProvider>().disconnectService(service);
    }
  }
}

class _CardOverflowMenu extends StatelessWidget {
  const _CardOverflowMenu({
    required this.service,
    required this.username,
    required this.isConnected,
    required this.isProfileDisplay,
    required this.unlinkedCount,
    required this.isPushing,
    required this.onSetProfileDisplay,
    required this.onPushLibrary,
    required this.onDisconnect,
  });

  final TrackerServiceId service;
  final String username;
  final bool isConnected;
  final bool isProfileDisplay;
  final int unlinkedCount;
  final bool isPushing;
  final VoidCallback onSetProfileDisplay;
  final VoidCallback onPushLibrary;
  final VoidCallback onDisconnect;

  Future<void> _openActionsSheet(BuildContext context) async {
    unawaited(HapticFeedback.selectionClick());
    await showKomaGlassSheet<void>(
      context: context,
      builder: (sheetCtx) {
        final koma = sheetCtx.komaColors;
        final hairline = sheetCtx.komaHairline(
          Colors.white.withValues(alpha: 0.08),
        );
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            4,
            16,
            MediaQuery.paddingOf(sheetCtx).bottom + 14,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 14),
                child: Row(
                  children: [
                    TrackerLogo(service: service, size: 36, borderRadius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            service.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sheetCtx.komaText.subtitle.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (username.isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              username,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sheetCtx.komaText.meta.copyWith(
                                color: koma.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (isConnected) ...[
                _TrackerSheetActionRow(
                  key: Key('set_profile_tracker_${service.id}'),
                  icon: isProfileDisplay
                      ? Icons.check_rounded
                      : Icons.person_outline_rounded,
                  title: isProfileDisplay
                      ? 'Shown on Profile'
                      : 'Show on Profile',
                  subtitle: isProfileDisplay
                      ? 'Currently displayed in your Profile header'
                      : 'Display this tracker’s avatar and name on Profile',
                  trailingBadge: isProfileDisplay ? 'Active' : null,
                  onTap: isProfileDisplay
                      ? null
                      : () {
                          Navigator.of(sheetCtx).pop();
                          onSetProfileDisplay();
                        },
                ),
                if (unlinkedCount > 0) ...[
                  const SizedBox(height: 6),
                  _TrackerSheetActionRow(
                    key: Key('push_library_menu_${service.id}'),
                    icon: Icons.upload_rounded,
                    title: 'Push library ($unlinkedCount)',
                    subtitle: isPushing
                        ? 'Pushing library in progress...'
                        : 'Auto-link & push unlinked titles to ${service.displayName}',
                    showChevron: !isPushing,
                    onTap: isPushing
                        ? null
                        : () {
                            Navigator.of(sheetCtx).pop();
                            onPushLibrary();
                          },
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Divider(height: 1, color: hairline),
                ),
              ],
              _TrackerSheetActionRow(
                key: Key('disconnect_tracker_${service.id}'),
                icon: Icons.link_off_rounded,
                title: 'Disconnect',
                subtitle: 'Stops syncing; keeps your local Koma library',
                destructive: true,
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  onDisconnect();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    return IconButton(
      key: Key('tracker_menu_${service.id}'),
      tooltip: '${service.displayName} options',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      icon: Icon(
        Icons.more_vert_rounded,
        size: 20,
        color: koma.textMuted,
      ),
      onPressed: () => _openActionsSheet(context),
    );
  }
}

class _TrackerSheetActionRow extends StatelessWidget {
  const _TrackerSheetActionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailingBadge,
    this.showChevron = false,
    this.destructive = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? trailingBadge;
  final bool showChevron;
  final bool destructive;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final fg = destructive ? AppColors.danger : koma.textPrimary;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: koma.surfaceHigh,
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 19,
                  color: destructive ? AppColors.danger : koma.textPrimary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: koma.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailingBadge != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: koma.surfaceHigh,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    trailingBadge!,
                    style: TextStyle(
                      color: koma.primary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ] else if (showChevron) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: koma.textMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LibraryPushPromptRow extends StatelessWidget {
  const _LibraryPushPromptRow({
    required this.service,
    required this.unlinkedCount,
    required this.onTap,
  });

  final TrackerServiceId service;
  final int unlinkedCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final titleNoun = unlinkedCount == 1 ? 'title' : 'titles';
    return Material(
      key: Key('push_library_prompt_${service.id}'),
      color: koma.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.upload_rounded,
                size: 18,
                color: koma.textPrimary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Push $unlinkedCount library $titleNoun',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: koma.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Auto-link & sync Koma library to ${service.displayName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: koma.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: koma.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LibraryPushProgressStrip extends StatelessWidget {
  const _LibraryPushProgressStrip({
    required this.service,
    required this.progress,
    required this.onCancel,
  });

  final TrackerServiceId service;
  final LibraryPushProgress progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    return Container(
      key: Key('push_library_progress_${service.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: koma.surfaceHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  progress.cancelled
                      ? 'Stopping...'
                      : 'Pushing library (${progress.processed}/${progress.total})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: koma.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: progress.cancelled ? null : onCancel,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                      color: progress.cancelled
                          ? koma.textMuted
                          : AppColors.danger,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress.fraction > 0 ? progress.fraction : null,
              minHeight: 4,
              backgroundColor: koma.surface,
              valueColor: AlwaysStoppedAnimation<Color>(koma.primary),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            progress.currentTitle.isNotEmpty
                ? '${progress.linked} linked · ${progress.currentTitle}'
                : '${progress.linked} linked',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: koma.textMuted,
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }
}

/// Standalone sync results card used only if a report arrives without an
/// attached tracker card (e.g. unit-test fixtures).
class _StandaloneSyncSummaryCard extends StatelessWidget {
  const _StandaloneSyncSummaryCard({required this.report});

  final SyncReport report;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final divider = context.komaHairline(
      Colors.white.withValues(alpha: 0.08),
    );
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: _SyncResultsSection(
          service: TrackerServiceId.anilist,
          report: report,
        ),
      ),
    );
  }
}

/// Post-sync outcome stat strip. Counts are the scan target; labels stay
/// muted, and any stat with title data opens its detail sheet on tap.
class _SyncResultsSection extends StatelessWidget {
  const _SyncResultsSection({
    required this.service,
    required this.report,
  });

  final TrackerServiceId service;
  final SyncReport report;

  String _statKeyPrefix() =>
      service == TrackerServiceId.anilist ? 'sync_stat' : 'sync_stat_${service.id}';

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final unmatchedTitles = [
      for (final e in report.unmatched)
        if (e.media.titleUserPreferred.isNotEmpty) e.media.titleUserPreferred,
    ];
    final prefix = _statKeyPrefix();
    final stats = <_SyncStat>[
      _SyncStat(
        keyName: '${prefix}_synced',
        label: 'Synced',
        count: report.syncedCount,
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
        keyName: '${prefix}_updated',
        label: 'Updated',
        count: report.updatedCount,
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
          keyName: '${prefix}_unmatched',
          label: 'Unmatched',
          count: report.unmatchedCount,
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
          keyName: '${prefix}_orphaned',
          label: 'Orphaned',
          count: report.orphanedCount,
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Sync results',
          style: TextStyle(
            color: colors.textMuted,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < stats.length; i++) ...[
              if (i > 0) Container(width: 1, height: 32, color: divider),
              Expanded(child: _SyncStatCell(stat: stats[i])),
            ],
          ],
        ),
      ],
    );
  }
}

class _SyncStat {
  const _SyncStat({
    required this.keyName,
    required this.label,
    required this.count,
    required this.onTap,
  });

  final String keyName;
  final String label;
  final int count;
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
          Text(
            '${stat.count}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              stat.label,
              maxLines: 1,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colors.textMuted,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: stat.onTap != null,
      label: '${stat.count} ${stat.label}',
      child: InkWell(
        key: Key(stat.keyName),
        onTap: stat.onTap,
        borderRadius: BorderRadius.circular(10),
        child: content,
      ),
    );
  }
}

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
            itemBuilder: (_, index) {
              final title = titles[index];
              return ListTile(
                onLongPress: () {
                  unawaited(Clipboard.setData(ClipboardData(text: title)));
                  unawaited(HapticFeedback.mediumImpact());
                  showKomaToast(
                    sheetContext,
                    message: 'Copied "$title" to clipboard',
                    icon: Icons.copy_rounded,
                  );
                },
                title: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sheetContext.komaText.bodyStrong,
                ),
              );
            },
          ),
        );
      },
    ),
  );
}

/// Per-device sync preferences. The settings store is NOT a ChangeNotifier,
/// so this group re-renders via [setState] after every toggle while writing
/// through the provider's live store instance.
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
    Key? key,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final koma = context.komaColors;
    return SwitchListTile(
      key: key,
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
      subtitle: 'Tried first when importing from trackers. '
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
    final tracker = context.watch<TrackerProvider>();
    final settings = tracker.settings;
    final catalog = context.watch<CatalogProvider>();
    final sources = catalog.orderedSources;
    final dividerColor = context.komaHairline(
      Colors.white.withValues(alpha: 0.08),
    );

    return Material(
      color: koma.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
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
              subtitle:
                  'Push completed chapters to connected trackers as you read',
              value: settings.autoSyncProgress,
              onChanged: (v) => setState(() => settings.autoSyncProgress = v),
            ),
            _buildSwitchTile(
              context,
              key: const ValueKey('integrations_auto_track_on_save_switch'),
              title: 'Auto-track when saved',
              subtitle: 'Automatically link and track newly saved manga',
              value: settings.autoTrackOnSave,
              onChanged: (v) => setState(() => settings.autoTrackOnSave = v),
            ),
            if (settings.autoTrackOnSave)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Choose which trackers auto-link on save',
                      style: TextStyle(
                        color: koma.textMuted,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final service in TrackerServiceId.values)
                          _AutoTrackTrackerChip(
                            service: service,
                            selected:
                                settings.autoTrackTrackers.contains(service),
                            connected: tracker.isConnectedTo(service),
                            onSelected: (enabled) => setState(
                              () => settings.setAutoTrackTracker(
                                service,
                                enabled,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            _buildSwitchTile(
              context,
              title: 'Automatically import new manga',
              subtitle: 'Auto-add unmatched titles from trackers during sync',
              value: settings.autoImportNew,
              onChanged: (v) => setState(() => settings.autoImportNew = v),
            ),
            _buildSwitchTile(
              context,
              title: 'Sync manga status',
              subtitle:
                  'Keep Reading, Completed, and other statuses in sync',
              value: settings.syncStatus,
              onChanged: (v) => setState(() => settings.syncStatus = v),
            ),
            _buildSwitchTile(
              context,
              title: 'Sync ratings',
              subtitle:
                  'Sync your 0–10 scores between Title Details and connected trackers',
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
                    color: koma.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Only titles saved to your library are synced to trackers. '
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

class _DiscoverySettingsCard extends StatelessWidget {
  const _DiscoverySettingsCard();

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final dividerColor = context.komaHairline(
      Colors.white.withValues(alpha: 0.08),
    );
    final prefs = SuggestionsPreferences.instance;

    return Material(
      color: koma.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Discovery',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'Choose which free databases power recommendations and related titles.',
              style: TextStyle(
                color: koma.textMuted,
                fontSize: 12,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 12),
            InkWell(
              key: const Key('integrations_suggestion_sources_tile'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => showSuggestionSourcesSheet(context),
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
                    Icon(
                      Icons.explore_outlined,
                      size: 20,
                      color: koma.textMuted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Suggestion sources',
                            style: TextStyle(
                              color: koma.textMuted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          ListenableBuilder(
                            listenable: prefs,
                            builder: (_, _) => Text(
                              prefs.summaryLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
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

class _AutoTrackTrackerChip extends StatelessWidget {
  const _AutoTrackTrackerChip({
    required this.service,
    required this.selected,
    required this.connected,
    required this.onSelected,
  });

  final TrackerServiceId service;
  final bool selected;
  final bool connected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final borderColor = selected
        ? koma.primary.withValues(alpha: 0.7)
        : context.komaHairline(Colors.white.withValues(alpha: 0.12));
    return FilterChip(
      key: ValueKey('auto_track_tracker_${service.id}'),
      selected: selected,
      showCheckmark: false,
      avatar: Opacity(
        opacity: connected ? 1.0 : 0.45,
        child: TrackerLogo(service: service, size: 18),
      ),
      label: Text(
        service.shortLabel,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: selected
              ? koma.textPrimary
              : (connected
                  ? koma.textMuted
                  : koma.textMuted.withValues(alpha: 0.65)),
        ),
      ),
      backgroundColor: koma.surfaceHigh.withValues(alpha: 0.55),
      selectedColor: koma.primary.withValues(alpha: 0.16),
      side: BorderSide(color: borderColor),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      onSelected: onSelected,
    );
  }
}

/// Horizontally flipped `Icons.sync_rounded` so the circular arrows point
/// clockwise, matching standard clockwise rotation in both idle and spinning
/// states.
class _SyncIcon extends StatelessWidget {
  const _SyncIcon({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Transform.flip(
      flipX: true,
      child: Icon(Icons.sync_rounded, size: size),
    );
  }
}

/// Spinning sync arrow - a looping clockwise rotation animation that must be
/// disposed with its state. Uses [_SyncIcon] so the arrows point in the
/// direction of rotation.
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
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      if (_spin.isAnimating) _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _spin,
      child: _SyncIcon(size: widget.radius * 2),
    );
  }
}
