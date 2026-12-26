import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/bookmark_provider.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/shell_metrics.dart';
import '../backup/backup_screen.dart';
import 'steps/onboarding_appearance_step.dart';
import 'steps/onboarding_reading_step.dart';
import 'steps/onboarding_sources_step.dart';
import 'steps/onboarding_trackers_step.dart';
import 'steps/onboarding_welcome_step.dart';

/// Five-step first-run setup flow:
/// Welcome -> Appearance -> Reading Style -> Sources & Backup -> Trackers.
///
/// Every step is optional and skippable, and the screen can also be replayed
/// from About (`replayMode: true`) without altering existing data.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onComplete,
    this.replayMode = false,
  });

  final FutureOr<void> Function() onComplete;
  final bool replayMode;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const int _totalSteps = 5;

  late final PageController _pageController = PageController();
  int _step = 0;
  bool _completing = false;
  int _restoredCount = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _goToStep(int index) async {
    final target = index.clamp(0, _totalSteps - 1);
    if (target == _step) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _step = target);
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(target);
    } else {
      await _pageController.animateToPage(
        target,
        duration: KomaDurations.medium2,
        curve: KomaEasing.emphasizedDecelerate,
      );
    }
  }

  Future<void> _finish() async {
    if (_completing) return;
    _completing = true;
    unawaited(HapticFeedback.selectionClick());
    await widget.onComplete();
  }

  Future<void> _openBackupRestore({required bool offerSkipAfterRestore}) async {
    final beforeCount = context.read<BookmarkProvider>().all.length;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const BackupScreen()),
    );
    if (!mounted) return;
    final afterCount = context.read<BookmarkProvider>().all.length;
    final added = afterCount - beforeCount;
    if (added > 0) {
      setState(() => _restoredCount = afterCount);
      if (offerSkipAfterRestore) {
        final jumpNow = await showKomaGlassDialog<bool>(
          context: context,
          title: 'Backup restored',
          content: Text(
            'Restored $afterCount ${afterCount == 1 ? 'title' : 'titles'} into your library. '
            'Jump straight to your library now, or continue customizing Koma?',
            style: TextStyle(
              color: context.komaColors.textMuted,
              fontSize: 14,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                'Continue setup',
                style: TextStyle(color: context.komaColors.textMuted),
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Open library'),
            ),
          ],
        );
        if (jumpNow == true && mounted) {
          await _finish();
        }
      }
    }
  }

  String get _primaryButtonLabel => switch (_step) {
        0 => 'Get started',
        const (_totalSteps - 1) => widget.replayMode ? 'Done' : 'Finish setup',
        _ => 'Continue',
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final hairline = context.komaHairline(Colors.white.withValues(alpha: 0.08));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: _step == 0 && widget.replayMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) {
          unawaited(_goToStep(_step - 1));
        }
      },
      child: Scaffold(
        backgroundColor: colors.background,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // Universal 56dp top chrome: Back · 5-segment progress · Skip
              SizedBox(
                height: kKomaAppBarHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: _step > 0 || widget.replayMode
                            ? IconButton(
                                key: const Key('onboarding_back_btn'),
                                tooltip: _step > 0 ? 'Back' : 'Close',
                                icon: Icon(
                                  _step > 0
                                      ? Icons.arrow_back_rounded
                                      : Icons.close_rounded,
                                  color: colors.textPrimary,
                                ),
                                onPressed: () {
                                  if (_step > 0) {
                                    unawaited(_goToStep(_step - 1));
                                  } else {
                                    unawaited(_finish());
                                  }
                                },
                              )
                            : null,
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: _StepProgressBars(
                            total: _totalSteps,
                            current: _step,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const Key('onboarding_skip_btn'),
                        onPressed: _finish,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 44),
                          foregroundColor: colors.textMuted,
                        ),
                        child: Text(widget.replayMode ? 'Close' : 'Skip'),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: PageView(
                  controller: _pageController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    OnboardingWelcomeStep(
                      restoredCount: _restoredCount,
                      onRestoreBackup: () =>
                          _openBackupRestore(offerSkipAfterRestore: true),
                      onJumpToLibrary: _restoredCount > 0 ? _finish : null,
                    ),
                    const OnboardingAppearanceStep(),
                    const OnboardingReadingStep(),
                    OnboardingSourcesStep(
                      onRestoreBackup: () =>
                          _openBackupRestore(offerSkipAfterRestore: false),
                    ),
                    const OnboardingTrackersStep(),
                  ],
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: colors.background,
                  border: Border(top: BorderSide(color: hairline)),
                ),
                padding: EdgeInsets.fromLTRB(
                  24,
                  14,
                  24,
                  bottomInset + 16,
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    key: const Key('onboarding_primary_cta'),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: () {
                      if (_step < _totalSteps - 1) {
                        unawaited(_goToStep(_step + 1));
                      } else {
                        unawaited(_finish());
                      }
                    },
                    child: Text(_primaryButtonLabel),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepProgressBars extends StatelessWidget {
  const _StepProgressBars({
    required this.total,
    required this.current,
  });

  final int total;
  final int current;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Row(
      children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: AnimatedContainer(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: 4,
              decoration: BoxDecoration(
                color: i <= current ? colors.primary : colors.surfaceHigh,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
