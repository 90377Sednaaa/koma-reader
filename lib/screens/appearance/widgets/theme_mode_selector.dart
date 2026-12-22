import 'package:material_ui/material_ui.dart';
import 'package:koma/models/appearance_settings.dart';
import 'package:koma/widgets/glass/koma_segmented_control.dart';

/// Tri-state capsule segmented button matching Mihon's theme mode control.
///
/// Thin wrapper over [KomaSegmentedControl] so the appearance screen and the
/// chapter/library filter rows share one selection surface.
class ThemeModeSelector extends StatelessWidget {
  const ThemeModeSelector({
    super.key,
    required this.selectedMode,
    required this.onModeSelected,
  });

  final ThemeModeOption selectedMode;
  final ValueChanged<ThemeModeOption> onModeSelected;

  @override
  Widget build(BuildContext context) {
    return KomaSegmentedControl<ThemeModeOption>(
      value: selectedMode,
      onChanged: onModeSelected,
      segments: [
        for (final mode in ThemeModeOption.values)
          KomaSegment(value: mode, label: mode.label),
      ],
    );
  }
}
