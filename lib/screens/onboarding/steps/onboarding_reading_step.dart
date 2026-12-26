import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/appearance_settings.dart';
import '../../../models/reader_mode.dart';
import '../../../providers/theme_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/koma_typography.dart';
import '../../../widgets/glass/koma_segmented_control.dart';
import '../../../widgets/reader_mode_icon.dart';

/// Step 3: Default reading direction (`reader_mode` SharedPreferences key used
/// by ReaderScreen & ReaderSettingsScreen) plus app-wide text size.
class OnboardingReadingStep extends StatefulWidget {
  const OnboardingReadingStep({super.key});

  @override
  State<OnboardingReadingStep> createState() => _OnboardingReadingStepState();
}

class _OnboardingReadingStepState extends State<OnboardingReadingStep> {
  static const _modePrefKey = 'reader_mode';

  ReaderMode _selectedMode = ReaderMode.vertical;

  @override
  void initState() {
    super.initState();
    _loadMode();
  }

  Future<void> _loadMode() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_modePrefKey);
    if (stored == null) return;
    for (final m in ReaderMode.values) {
      if (m.name == stored && mounted) {
        setState(() => _selectedMode = m);
        return;
      }
    }
  }

  Future<void> _selectMode(ReaderMode mode) async {
    setState(() => _selectedMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modePrefKey, mode.name);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final theme = context.watch<ThemeProvider>();
    final hairline = context.komaHairline(Colors.white.withValues(alpha: 0.08));

    const options = <(ReaderMode, String, String)>[
      (
        ReaderMode.vertical,
        'Vertical scroll',
        'Continuous strip — best for webtoons & manhwa',
      ),
      (
        ReaderMode.rtl,
        'Right to left',
        'Classic Japanese manga page direction',
      ),
      (
        ReaderMode.ltr,
        'Left to right',
        'Western comics and left-to-right releases',
      ),
    ];

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'How do you read?',
            style: context.komaText.display.copyWith(
              height: 1.15,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Choose your default reading direction. You can override it per series inside the reader.',
            style: context.komaText.bodySmall.copyWith(
              color: colors.textMuted,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          for (final (mode, title, subtitle) in options) ...[
            _ReadingModeOptionCard(
              key: Key('onboarding_reader_mode_${mode.name}'),
              mode: mode,
              title: title,
              subtitle: subtitle,
              selected: _selectedMode == mode,
              hairline: hairline,
              onTap: () => _selectMode(mode),
            ),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 14),
          Text(
            'Text size',
            style: context.komaText.bodyStrong.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            'Applies across menus, cards, and chapter lists.',
            style: context.komaText.meta.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: 12),
          KomaSegmentedControl<AppFontSize>(
            key: const Key('onboarding_font_size_control'),
            value: theme.fontSize,
            onChanged: (size) => theme.setFontSize(size),
            segments: [
              for (final size in AppFontSize.values)
                KomaSegment(value: size, label: size.label),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReadingModeOptionCard extends StatelessWidget {
  const _ReadingModeOptionCard({
    super.key,
    required this.mode,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.hairline,
    required this.onTap,
  });

  final ReaderMode mode;
  final String title;
  final String subtitle;
  final bool selected;
  final Color hairline;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? colors.primary : hairline,
          width: selected ? 1.75 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colors.surfaceHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: ReaderModeIcon(
                  mode: mode,
                  size: 22,
                  color: selected ? colors.primary : colors.textPrimary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: context.komaText.bodyStrong),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: context.komaText.meta.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 22,
                color: selected ? colors.primary : colors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
