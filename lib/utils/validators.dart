/// Shared form-validation helpers for the auth screens.
class Validators {
  Validators._();

  static final RegExp _emailRegExp = RegExp(
    r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$',
  );

  static final RegExp _usernameRegExp = RegExp(r'^[a-zA-Z0-9_]{3,20}$');

  static String? email(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return 'Email is required';
    if (!_emailRegExp.hasMatch(v)) return 'Enter a valid email address';
    return null;
  }

  static String? password(String? value) {
    final v = value ?? '';
    if (v.isEmpty) return 'Password is required';
    if (v.length < 6) return 'Use at least 6 characters';
    return null;
  }

  static String? username(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return 'Username is required';
    if (!_usernameRegExp.hasMatch(v)) {
      return '3-20 characters: letters, numbers or underscores';
    }
    return null;
  }

  /// Returns a validator closure that checks the confirmation against the
  /// current password field (avoids duplicating state).
  static String? Function(String?) confirmPassword(String Function() password) {
    return (String? value) {
      final v = value ?? '';
      if (v.isEmpty) return 'Please confirm your password';
      if (v != password()) return 'Passwords do not match';
      return null;
    };
  }
}
