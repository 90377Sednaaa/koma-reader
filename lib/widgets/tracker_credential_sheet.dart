/// IME-safe credential login sheet for zero-secret trackers (Kitsu,
/// MangaUpdates). Passwords are sent once over HTTPS to obtain a session token
/// and never persisted on device.
library;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import '../tracker/tracker_service_id.dart';
import 'form_notice.dart';
import 'glass/glass.dart';
import 'tracker_badge.dart';

/// Opens a login sheet for [service]. [onSubmit] returns `null` on success or
/// an inline error message to display inside the sheet.
Future<bool> showTrackerCredentialSheet(
  BuildContext context, {
  required TrackerServiceId service,
  required Future<String?> Function(String username, String password) onSubmit,
}) async {
  final result = await showKomaGlassSheet<bool>(
    context: context,
    title: 'Connect ${service.displayName}',
    subtitle: 'Sign in with your account credentials.',
    isScrollControlled: true,
    trailingAction: TrackerLogo(service: service, size: 28, borderRadius: 7),
    builder: (sheetContext) => _TrackerCredentialForm(
      service: service,
      onSubmit: onSubmit,
      onSuccess: () => Navigator.of(sheetContext).pop(true),
    ),
  );
  return result == true;
}

class _TrackerCredentialForm extends StatefulWidget {
  const _TrackerCredentialForm({
    required this.service,
    required this.onSubmit,
    required this.onSuccess,
  });

  final TrackerServiceId service;
  final Future<String?> Function(String username, String password) onSubmit;
  final VoidCallback onSuccess;

  @override
  State<_TrackerCredentialForm> createState() => _TrackerCredentialFormState();
}

class _TrackerCredentialFormState extends State<_TrackerCredentialForm> {
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final user = _usernameCtrl.text.trim();
    final pass = _passwordCtrl.text;
    if (user.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Enter both your username and password.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final error = await widget.onSubmit(user, pass);
    if (!mounted) return;
    if (error == null) {
      widget.onSuccess();
      return;
    }
    setState(() {
      _submitting = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final userLabel = widget.service == TrackerServiceId.kitsu
        ? 'Email or username'
        : 'Username';

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Your password is sent directly to ${widget.service.displayName} to obtain a session token and is never stored on this device.',
            style: context.komaText.meta.copyWith(
              color: koma.textMuted,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: Key('credential_username_${widget.service.id}'),
            controller: _usernameCtrl,
            enabled: !_submitting,
            autofillHints: const [AutofillHints.username],
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: userLabel,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: Key('credential_password_${widget.service.id}'),
            controller: _passwordCtrl,
            enabled: !_submitting,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Password',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              suffixIcon: IconButton(
                tooltip: _obscure ? 'Show password' : 'Hide password',
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            FormNotice(message: _error!, kind: NoticeKind.error),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: Key('credential_submit_${widget.service.id}'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: _submitting ? null : _submit,
            child: _submitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text('Sign in to ${widget.service.displayName}'),
          ),
        ],
      ),
    );
  }
}
