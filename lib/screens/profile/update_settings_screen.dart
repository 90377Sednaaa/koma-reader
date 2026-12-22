import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/bookmark_provider.dart';
import '../../providers/updates_provider.dart';
import '../../services/background_update_scheduler.dart';
import '../../services/update_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';

/// Mihon-style Library & Chapter Updates settings screen: configures automatic
/// update cadence, Smart Update skip rules, and global category exclusions.
class UpdateSettingsScreen extends StatefulWidget {
  const UpdateSettingsScreen({
    super.key,
    this.settingsStore,
    this.lastCheckedAtOverride,
  });

  final UpdateSettingsStore? settingsStore;

  /// Optional timestamp override for tests or previews without [UpdatesProvider].
  final DateTime? lastCheckedAtOverride;

  @override
  State<UpdateSettingsScreen> createState() => _UpdateSettingsScreenState();
}

class _UpdateSettingsScreenState extends State<UpdateSettingsScreen> {
  UpdateSettingsStore _resolveStore(BuildContext context) {
    if (widget.settingsStore != null) return widget.settingsStore!;
    try {
      return context.watch<UpdateSettingsStore?>() ??
          UpdateSettingsStore.instance;
    } catch (_) {
      return UpdateSettingsStore.instance;
    }
  }

  @override
  void initState() {
    super.initState();
    final store = widget.settingsStore ?? UpdateSettingsStore.instance;
    if (!store.loaded) {
      store.load();
    }
  }

  Future<void> _pickIncludedStatuses(
    BuildContext context,
    UpdateSettingsStore store,
  ) async {
    await showKomaGlassSheet<void>(
      context: context,
      title: 'Statuses included in updates',
      subtitle: 'Choose which library reading statuses are checked automatically',
      builder: (sheetCtx) => ListenableBuilder(
        listenable: store,
        builder: (ctx, _) {
          final colors = ctx.komaColors;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.65,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                for (final status in UpdateEligibleStatus.values)
                  CheckboxListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    activeColor: colors.primary,
                    controlAffinity: ListTileControlAffinity.trailing,
                    value: store.includedStatuses.contains(status),
                    title: Text(
                      status.label,
                      style: ctx.komaText.bodyStrong,
                    ),
                    subtitle: Text(
                      status.description,
                      style: ctx.komaText.bodySmall.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    onChanged: (checked) {
                      if (checked == null) return;
                      store.toggleIncludedStatus(status, checked);
                    },
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => store.setIncludedStatuses(
                        UpdateEligibleStatus.defaultIncluded,
                      ),
                      child: const Text('Reset defaults'),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _pickInterval(
    BuildContext context,
    UpdateSettingsStore store,
  ) async {
    final colors = context.komaColors;
    await showKomaGlassSheet<void>(
      context: context,
      title: 'Automatic updates',
      subtitle: 'Schedules background checks and catches up on launch or resume',
      builder: (sheetCtx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          for (final option in AutoUpdateInterval.values)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: Text(
                option.label,
                style: context.komaText.bodyStrong.copyWith(
                  color: store.interval == option
                      ? colors.primary
                      : colors.textPrimary,
                ),
              ),
              trailing: store.interval == option
                  ? Icon(Icons.check_rounded, color: colors.primary, size: 20)
                  : null,
              onTap: () {
                store.setInterval(option);
                Navigator.of(sheetCtx).pop();
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final store = _resolveStore(context);

    List<String> categories = const [];
    try {
      categories = context.watch<BookmarkProvider?>()?.categoryNames ?? const [];
    } catch (_) {}

    DateTime? lastCheckedAt = widget.lastCheckedAtOverride;
    if (lastCheckedAt == null) {
      try {
        lastCheckedAt = context.watch<UpdatesProvider?>()?.lastCheck;
      } catch (_) {}
    }

    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: colors.background,
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AppTopBar(
                  title: 'Library & Chapter Updates',
                  plainBack: true,
                  showDownloads: false,
                ),
                Expanded(
                  child: ListView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      _SectionLabel('AUTOMATIC SCHEDULE'),
                      const SizedBox(height: 8),
                      KomaGlassCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 4,
                              ),
                              leading: Icon(
                                Icons.schedule_rounded,
                                size: 21,
                                color: colors.textMuted,
                              ),
                              title: Text(
                                'Automatic updates',
                                style: context.komaText.bodyStrong,
                              ),
                              subtitle: Text(
                                switch (store.interval) {
                                  AutoUpdateInterval.never =>
                                    'Manual refresh only (Never)',
                                  AutoUpdateInterval.onLaunch =>
                                    'Every time you open Koma',
                                  _ =>
                                    '${store.interval.label} in background & on resume',
                                },
                                style: context.komaText.bodySmall,
                              ),
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                color: colors.textMuted,
                              ),
                              onTap: () => _pickInterval(context, store),
                            ),
                            _RowDivider(),
                            ListTile(
                              key: const ValueKey('update_last_checked_row'),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 2,
                              ),
                              leading: Icon(
                                Icons.history_rounded,
                                size: 21,
                                color: colors.textMuted,
                              ),
                              title: Text(
                                'Last updated',
                                style: context.komaText.bodyStrong,
                              ),
                              subtitle: Text(
                                _formatLastUpdated(lastCheckedAt, DateTime.now()),
                                style: context.komaText.bodySmall,
                              ),
                            ),
                            if (BackgroundUpdateScheduler
                                .isPeriodicBackgroundInterval(
                              store.interval,
                            )) ...[
                              _RowDivider(),
                              _SmartToggleRow(
                                title: 'Only on Wi-Fi',
                                subtitle:
                                    'Wait for an unmetered Wi-Fi connection before background checks',
                                value: store.backgroundWifiOnly,
                                onChanged: store.setBackgroundWifiOnly,
                              ),
                              _RowDivider(),
                              _SmartToggleRow(
                                title: 'Only while charging',
                                subtitle:
                                    'Delay background checks until the device is plugged in',
                                value: store.backgroundChargingOnly,
                                onChanged: store.setBackgroundChargingOnly,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      _SectionLabel('STATUSES INCLUDED IN UPDATES'),
                      const SizedBox(height: 8),
                      KomaGlassCard(
                        padding: EdgeInsets.zero,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 4,
                          ),
                          leading: Icon(
                            Icons.filter_list_rounded,
                            size: 21,
                            color: colors.textMuted,
                          ),
                          title: Text(
                            'Statuses included in updates',
                            style: context.komaText.bodyStrong,
                          ),
                          subtitle: Text(
                            store.includedStatusesSummary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.komaText.bodySmall.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: colors.textMuted,
                          ),
                          onTap: () => _pickIncludedStatuses(context, store),
                        ),
                      ),
                      const SizedBox(height: 22),
                      _SectionLabel('SMART UPDATE RULES'),
                      const SizedBox(height: 8),
                      KomaGlassCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            _SmartToggleRow(
                              title: 'Skip titles with unread chapters',
                              subtitle:
                                  'Skip series that still have unread chapters',
                              value: store.skipWithUnread,
                              onChanged: store.setSkipWithUnread,
                            ),
                            _RowDivider(),
                            _SmartToggleRow(
                              title: 'Skip not-started titles',
                              subtitle: store.includedStatuses
                                      .contains(UpdateEligibleStatus.planToRead)
                                  ? 'Skip series with 0 chapters read (overrides Plan to Read)'
                                  : 'Skip saved series you have not started reading',
                              value: store.skipNotStarted,
                              onChanged: store.setSkipNotStarted,
                            ),
                            _RowDivider(),
                            _SmartToggleRow(
                              title: 'Skip finished or cancelled series',
                              subtitle:
                                  'Exclude series whose publication status is Finished or Cancelled',
                              value: store.skipCompletedOrDropped,
                              onChanged: store.setSkipCompletedOrDropped,
                            ),
                            _RowDivider(),
                            _SmartToggleRow(
                              title: 'Predict release schedule',
                              subtitle:
                                  'Space checks by release cadence and back off dormant series up to 28 days',
                              value: store.useReleaseCadence,
                              onChanged: store.setUseReleaseCadence,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      _SectionLabel('CATEGORIES INCLUDED IN GLOBAL UPDATES'),
                      const SizedBox(height: 8),
                      KomaGlassCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (categories.isEmpty)
                              Text(
                                'No library categories created yet. All non-muted titles follow Smart Update rules above.',
                                style: context.komaText.bodySmall.copyWith(
                                  color: colors.textMuted,
                                ),
                              )
                            else ...[
                              Text(
                                'Selected categories run during global updates. Pull down inside a specific category tab in Library to force-check it anytime.',
                                style: context.komaText.bodySmall.copyWith(
                                  color: colors.textMuted,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final cat in categories)
                                    KomaGlassPill(
                                      label: cat,
                                      compact: true,
                                      selected: !store.excludedCategories
                                          .contains(cat),
                                      onTap: () => store.toggleCategoryExcluded(
                                        cat,
                                        !store.excludedCategories.contains(cat),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      _SectionLabel('NOTIFICATIONS'),
                      const SizedBox(height: 8),
                      KomaGlassCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            _SmartToggleRow(
                              title: 'New chapter notifications',
                              subtitle:
                                  'Show one grouped notification when sweeps find newly published chapters',
                              value: store.notifyOnNewChapters,
                              onChanged: store.setNotifyOnNewChapters,
                            ),
                            if (store.notifyOnNewChapters) ...[
                              _RowDivider(),
                              _SmartToggleRow(
                                title: 'Hide titles in notifications',
                                subtitle:
                                    'Show only chapter and title counts on the lock screen',
                                value: store.hideNotificationContent,
                                onChanged: store.setHideNotificationContent,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: context.komaText.eyebrow.copyWith(
          color: context.komaColors.textMuted,
        ),
      ),
    );
  }
}

class _SmartToggleRow extends StatelessWidget {
  const _SmartToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      title: Text(title, style: context.komaText.bodyStrong),
      subtitle: Text(
        subtitle,
        style: context.komaText.bodySmall.copyWith(
          color: context.komaColors.textMuted,
        ),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _RowDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Divider(
      color: context.komaHairline(const Color(0x12FFFFFF)),
      height: 1,
      indent: 18,
    );
  }
}

String _formatLastUpdated(DateTime? lastCheck, DateTime now) {
  if (lastCheck == null) return 'Never checked';
  final local = lastCheck.toLocal();
  final localNow = now.toLocal();
  final diff = localNow.difference(local);
  final timeStr = _formatClockTime(local);

  if (diff.inSeconds < 60 && !diff.isNegative) {
    return 'Just now · $timeStr';
  }
  if (diff.inMinutes < 60 && !diff.isNegative) {
    return '${diff.inMinutes}m ago · $timeStr';
  }
  final today = DateTime(localNow.year, localNow.month, localNow.day);
  final checkDay = DateTime(local.year, local.month, local.day);
  final dayDelta = today.difference(checkDay).inDays;
  if (dayDelta == 0) {
    return 'Today, $timeStr';
  }
  if (dayDelta == 1) {
    return 'Yesterday, $timeStr';
  }
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final month = months[local.month - 1];
  if (local.year == localNow.year) {
    return '$month ${local.day}, $timeStr';
  }
  return '$month ${local.day}, ${local.year} · $timeStr';
}

String _formatClockTime(DateTime dt) {
  final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final minute = dt.minute.toString().padLeft(2, '0');
  final period = dt.hour >= 12 ? 'PM' : 'AM';
  return '$hour12:$minute $period';
}
