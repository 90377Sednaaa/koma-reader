import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/app_lock_service.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'koma_vector_logo.dart';

/// Full-screen lifecycle-aware biometric lock overlay wrapping the navigator.
class AppLockOverlay extends StatefulWidget {
  const AppLockOverlay({
    super.key,
    required this.child,
    this.service,
  });

  final Widget child;
  final AppLockService? service;

  @override
  State<AppLockOverlay> createState() => _AppLockOverlayState();
}

class _AppLockOverlayState extends State<AppLockOverlay>
    with WidgetsBindingObserver {
  late final AppLockService _service = widget.service ?? AppLockService.instance;
  bool _prompting = false;
  DateTime? _ignoreResumeUntil;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.addListener(_onServiceChanged);
    if (_service.isLocked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _service.isLocked) unawaited(_promptUnlock());
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Ignore pause/resume events triggered by the OS BiometricPrompt sheet
    // itself so unlocking never bounces straight back into a second prompt.
    if (_prompting) return;
    final now = DateTime.now();
    if (_ignoreResumeUntil != null && now.isBefore(_ignoreResumeUntil!)) {
      return;
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _service.onAppBackgrounded(now);
    } else if (state == AppLifecycleState.resumed) {
      _service.onAppResumed(now);
      if (_service.isLocked && !_prompting) {
        unawaited(_promptUnlock());
      }
    }
  }

  Future<void> _promptUnlock() async {
    if (_prompting) return;
    _prompting = true;
    try {
      await _service.unlockWithBiometrics();
    } finally {
      _ignoreResumeUntil = DateTime.now().add(const Duration(milliseconds: 350));
      _prompting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final errorText = _service.lastAuthError;
    return Stack(
      children: [
        widget.child,
        if (_service.isLocked)
          Positioned.fill(
            child: Material(
              key: const ValueKey('app_lock_overlay'),
              color: context.komaColors.background,
              child: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const KomaVectorLogo(width: 72, showWordmark: false),
                        const SizedBox(height: 18),
                        Text(
                          'Koma is locked',
                          style: context.komaText.title.copyWith(
                            color: context.komaColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Authenticate to access your library',
                          textAlign: TextAlign.center,
                          style: context.komaText.bodySmall.copyWith(
                            color: context.komaColors.textMuted,
                          ),
                        ),
                        if (errorText != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            errorText,
                            key: const ValueKey('app_lock_error_text'),
                            textAlign: TextAlign.center,
                            style: context.komaText.meta.copyWith(
                              color: AppColors.danger,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          key: const ValueKey('app_lock_unlock_button'),
                          onPressed: _promptUnlock,
                          icon: const Icon(Icons.fingerprint_rounded),
                          label: const Text('Unlock'),
                        ),
                        if (_service.authUnavailable) ...[
                          const SizedBox(height: 10),
                          TextButton(
                            key: const ValueKey('app_lock_disable_recovery'),
                            onPressed: () => unawaited(_service.setEnabled(false)),
                            child: const Text('Disable app lock'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
