import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// A fully custom, on-brand text field.
///
/// Deliberately avoids Material's [InputDecoration]: the label sits *above*
/// the field as a small tracked uppercase tag, and the
/// field is a tall rounded container with an icon chip that lights up on
/// focus. Invalid input triggers a quick horizontal shake, and the inline
/// error auto-dismisses after 3 seconds.
class AuthTextField extends StatefulWidget {
  const AuthTextField({
    super.key,
    required this.label,
    required this.icon,
    required this.controller,
    this.hint,
    this.obscure = false,
    this.validator,
    this.keyboardType,
    this.textInputAction,
    this.onSubmitted,
    this.enabled = true,
    this.autofillHints,
  });

  /// Shown above the field, rendered uppercase with wide tracking.
  final String label;
  final IconData icon;
  final TextEditingController controller;
  final String? hint;
  final bool obscure;
  final String? Function(String?)? validator;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final void Function(String)? onSubmitted;
  final bool enabled;
  final List<String>? autofillHints;

  @override
  State<AuthTextField> createState() => _AuthTextFieldState();
}

class _AuthTextFieldState extends State<AuthTextField>
    with SingleTickerProviderStateMixin {
  final FocusNode _focus = FocusNode();
  late bool _obscured = widget.obscure;
  String? _errorText;
  Timer? _errorTimer;

  // Quick left-right shake shown whenever validation fails.
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  late final Animation<double> _shakeOffset = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(0), weight: 8),
    TweenSequenceItem(tween: Tween(begin: 0.0, end: -7.0), weight: 18),
    TweenSequenceItem(tween: Tween(begin: -7.0, end: 7.0), weight: 26),
    TweenSequenceItem(tween: Tween(begin: 7.0, end: -4.0), weight: 22),
    TweenSequenceItem(tween: Tween(begin: -4.0, end: 0.0), weight: 26),
  ]).animate(CurvedAnimation(parent: _shake, curve: Curves.easeOut));

  @override
  void initState() {
    super.initState();
    // Rebuild every field when primary focus moves so the previous icon
    // clears at the same time the newly focused icon becomes active.
    FocusManager.instance.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  String? _validate(String? v) {
    final err = widget.validator?.call(v);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (err != null) {
        _errorTimer?.cancel();
        setState(() => _errorText = err);
        _shake.forward(from: 0);
        // Persist until the user changes the input (see _onChanged).
        // Auto-hiding after 3s left an invalid field looking valid.
      } else if (_errorText != null) {
        setState(() => _errorText = null);
      }
    });
    return err;
  }

  void _onChanged(String v) {
    if (_errorText != null) {
      _errorTimer?.cancel();
      setState(() => _errorText = null);
    }
  }

  @override
  void dispose() {
    _errorTimer?.cancel();
    FocusManager.instance.removeListener(_onFocusChanged);
    _focus.dispose();
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only the field that owns primary focus gets the active treatment.
    final focused = FocusManager.instance.primaryFocus == _focus;
    final hasError = _errorText != null;
    final colors = context.komaColors;

    final Color iconColor = focused ? colors.primary : colors.textMuted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ---- Custom label tag ----
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Row(
            children: [
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 180),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.8,
                  color: hasError
                      ? AppColors.danger
                      : focused
                      ? colors.primary
                      : colors.textMuted.withValues(alpha: 0.85),
                ),
                child: Text(widget.label.toUpperCase()),
              ),
            ],
          ),
        ),

        // ---- Field (shakes horizontally on error) ----
        AnimatedBuilder(
          animation: _shakeOffset,
          builder: (context, child) => Transform.translate(
            offset: Offset(_shakeOffset.value, 0),
            child: child,
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            height: 56,
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                // Icon chip - lights up with the brand color on focus.
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: focused
                        ? colors.primary.withValues(alpha: 0.14)
                        : colors.surfaceHigh,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(widget.icon, size: 18, color: iconColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: widget.controller,
                    focusNode: _focus,
                    enabled: widget.enabled,
                    obscureText: _obscured,
                    keyboardType: widget.keyboardType,
                    textInputAction: widget.textInputAction,
                    onFieldSubmitted: widget.onSubmitted,
                    validator: _validate,
                    onChanged: _onChanged,
                    autofillHints: widget.autofillHints,
                    cursorColor: colors.primary,
                    cursorWidth: 2,
                    cursorRadius: const Radius.circular(2),
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 15,
                      letterSpacing: 0.2,
                    ),
                    // Keep validation for the Form, but render its error only
                    // in the custom message below.
                    errorBuilder: (_, _) => const SizedBox.shrink(),
                    // Explicitly override the theme so focus/error borders
                    // cannot be added by InputDecorator.
                    decoration:
                        InputDecoration.collapsed(
                          hintText: widget.hint,
                          hintStyle: TextStyle(
                            color: colors.textMuted.withValues(alpha: 0.55),
                            fontSize: 14,
                          ),
                        ).copyWith(
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          focusedErrorBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                        ),
                  ),
                ),
                if (widget.obscure)
                  IconButton(
                    iconSize: 19,
                    onPressed: () => setState(() => _obscured = !_obscured),
                    icon: Icon(
                      _obscured
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      color: colors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
        ),

        // ---- Inline validation message (auto-hides after 3 s) ----
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          alignment: Alignment.topLeft,
          child: _errorText == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(left: 8, top: 8),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 14,
                        color: AppColors.danger,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _errorText!,
                            style: const TextStyle(
                              color: AppColors.danger,
                              fontSize: 12,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
