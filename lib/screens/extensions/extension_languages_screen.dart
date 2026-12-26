import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/mihon/mihon_extension_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../profile/profile_list_widgets.dart';

/// Human-readable display names for standard Mihon extension language codes.
const Map<String, String> kExtensionLanguageNames = {
  'en': 'English',
  'id': 'Indonesian',
  'es': 'Spanish',
  'pt-br': 'Portuguese (Brazil)',
  'pt': 'Portuguese',
  'fr': 'French',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh': 'Chinese',
  'zh-hans': 'Chinese (Simplified)',
  'zh-hant': 'Chinese (Traditional)',
  'de': 'German',
  'it': 'Italian',
  'ru': 'Russian',
  'vi': 'Vietnamese',
  'th': 'Thai',
  'ar': 'Arabic',
  'tr': 'Turkish',
  'pl': 'Polish',
};

/// Formats a raw extension language code (e.g. `en`, `all`, `multi`, `pt-br`)
/// into a clean user-facing label.
String formatExtensionLanguageName(String lang) {
  final clean = lang.trim().toLowerCase();
  if (clean.isEmpty || clean == 'all') return 'All';
  if (clean == 'multi') return 'Multi';
  return kExtensionLanguageNames[clean] ?? clean.toUpperCase();
}

/// Concise summary string for Settings / Filter badges reflecting both
/// [MihonExtensionService.enabledLanguages] and
/// [MihonExtensionService.multiLanguageEnabled].
String formatEnabledLanguagesSummary(
  Set<String> enabled, {
  bool multiLanguageEnabled = true,
}) {
  if (enabled.isEmpty && multiLanguageEnabled) return 'All languages';
  if (enabled.isEmpty && !multiLanguageEnabled) {
    return 'All languages (Multi off)';
  }
  final sorted = enabled.toList()
    ..sort((a, b) {
      if (a == 'en') return -1;
      if (b == 'en') return 1;
      return a.compareTo(b);
    });
  final labels = <String>[
    if (multiLanguageEnabled) 'MULTI',
    ...sorted.map((c) => c.toUpperCase()),
  ];
  if (labels.length <= 4) return labels.join(', ');
  return '${labels.take(3).join(', ')} +${labels.length - 3}';
}

/// Dedicated page for toggling which extension/source languages are enabled
/// across Discover, source pickers, global search, and migration.
class ExtensionLanguagesScreen extends StatelessWidget {
  const ExtensionLanguagesScreen({
    super.key,
    this.service,
    this.extraLanguageCodes = const [],
  });

  final MihonExtensionService? service;

  /// Additional language codes discovered in configured repositories so
  /// uncommon languages appear automatically alongside the standard list.
  final Iterable<String> extraLanguageCodes;

  List<String> _orderedLanguageCodes(MihonExtensionService extService) {
    final installedCodes = extService.installedLanguageCodes();
    final enabledCodes = extService.enabledLanguages.toList()..sort();
    final ordered = <String>[];
    final seen = <String>{};

    void add(String raw) {
      final clean = raw.trim().toLowerCase();
      if (clean.isEmpty || clean == 'all' || clean == 'multi') return;
      if (seen.add(clean)) ordered.add(clean);
    }

    // Keep English first, then currently enabled/installed languages, then
    // standard curated languages and any repository-specific extras.
    add('en');
    for (final c in enabledCodes) {
      add(c);
    }
    for (final c in installedCodes) {
      add(c);
    }
    for (final c in kExtensionLanguageNames.keys) {
      add(c);
    }
    final extras = extraLanguageCodes
        .map((c) => c.trim().toLowerCase())
        .where((c) => c.isNotEmpty && c != 'all' && c != 'multi')
        .toList()
      ..sort();
    for (final c in extras) {
      add(c);
    }
    return ordered;
  }

  @override
  Widget build(BuildContext context) {
    final extService = service ?? MihonExtensionService.instance;
    final colors = context.komaColors;

    return ListenableBuilder(
      listenable: extService,
      builder: (context, _) {
        final enabled = extService.enabledLanguages;
        final multiEnabled = extService.multiLanguageEnabled;
        final isAllMode = enabled.isEmpty;
        final hasFilter = extService.hasActiveLanguageFilter;
        final allCodes = _orderedLanguageCodes(extService);

        return Scaffold(
          backgroundColor: colors.background,
          body: KomaFrostedPageLayout(
            topBar: AppTopBar(
              title: 'Enabled languages',
              plainBack: true,
              actions: [
                if (hasFilter)
                  TextButton(
                    key: const Key('languages_reset_button'),
                    onPressed: () {
                      unawaited(extService.setEnabledLanguages(const {}));
                      unawaited(extService.setMultiLanguageEnabled(true));
                    },
                    child: const Text('Reset'),
                  ),
              ],
            ),
            bodyBuilder: (context, topInset) => ListView(
              clipBehavior: Clip.none,
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                20,
                topInset + 10,
                20,
                MediaQuery.paddingOf(context).bottom + 32,
              ),
              children: [
                ProfileSectionGroup(
                  label: 'General',
                  children: [
                    ProfileListTile(
                      key: const Key('language_toggle_all'),
                      icon: Icons.public_rounded,
                      title: 'All languages',
                      subtitle: isAllMode
                          ? 'Showing extensions in every language'
                          : 'Filtering to selected languages below',
                      trailing: Switch.adaptive(
                        value: isAllMode,
                        onChanged: (value) {
                          if (value) {
                            unawaited(extService.setEnabledLanguages(const {}));
                          } else {
                            unawaited(
                              extService.setEnabledLanguages(const {'en'}),
                            );
                          }
                        },
                      ),
                      onTap: () {
                        if (isAllMode) {
                          unawaited(
                            extService.setEnabledLanguages(const {'en'}),
                          );
                        } else {
                          unawaited(extService.setEnabledLanguages(const {}));
                        }
                      },
                    ),
                    const ProfileListDivider(),
                    ProfileListTile(
                      key: const Key('language_toggle_multi'),
                      icon: Icons.translate_rounded,
                      title: 'Multi',
                      subtitle: 'Multi-language extensions (All / Multi)',
                      trailing: Switch.adaptive(
                        value: multiEnabled,
                        onChanged: (value) => unawaited(
                          extService.setMultiLanguageEnabled(value),
                        ),
                      ),
                      onTap: () => unawaited(
                        extService.setMultiLanguageEnabled(!multiEnabled),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (isAllMode)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                    child: Text(
                      'All languages are active. Turn on any language below to filter to specific languages.',
                      style: context.komaText.bodySmall,
                    ),
                  ),
                ProfileSectionGroup(
                  label: 'Languages',
                  children: [
                    for (var i = 0; i < allCodes.length; i++) ...[
                      if (i > 0) const ProfileListDivider(),
                      Builder(
                        builder: (context) {
                          final code = allCodes[i];
                          final isOn = enabled.contains(code);
                          final label = formatExtensionLanguageName(code);
                          void toggle(bool next) {
                            final updated = Set<String>.of(enabled);
                            if (next) {
                              updated.add(code);
                            } else {
                              updated.remove(code);
                            }
                            unawaited(extService.setEnabledLanguages(updated));
                          }

                          return ProfileListTile(
                            key: Key('language_toggle_$code'),
                            dense: true,
                            leading: Container(
                              width: 34,
                              height: 24,
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: colors.surfaceHigh,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  code.toUpperCase(),
                                  style: context.komaText.meta.copyWith(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: isOn
                                        ? colors.textPrimary
                                        : colors.textMuted,
                                  ),
                                ),
                              ),
                            ),
                            title: label,
                            trailing: Switch.adaptive(
                              value: isOn,
                              onChanged: toggle,
                            ),
                            onTap: () => toggle(!isOn),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
