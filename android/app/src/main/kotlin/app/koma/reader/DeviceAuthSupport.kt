package app.koma.reader

/**
 * Pure JVM-testable SDK gating rules for Android App Lock authentication.
 *
 * Keeps [MainActivity.canAuthenticateDevice] strictly aligned with what
 * [MainActivity.authenticateDevice] can actually present so users are never
 * allowed to enable App Lock on a device that cannot unlock it:
 * - API 24–27: [android.hardware.biometrics.BiometricPrompt] does not exist -> `false`.
 * - API 28 (P): `BiometricPrompt` supports enrolled biometrics only (no
 *   `setDeviceCredentialAllowed`), so PIN-only devices return `false`.
 * - API 29 (Q): `setDeviceCredentialAllowed(true)` works -> `isDeviceSecure`.
 * - API 30+ (R): `BiometricManager.canAuthenticate(BIOMETRIC_WEAK | DEVICE_CREDENTIAL)`.
 */
object DeviceAuthSupport {
    const val MIN_BIOMETRIC_PROMPT_SDK: Int = 28 // Android 9 (P)
    const val DEVICE_CREDENTIAL_PROMPT_SDK: Int = 29 // Android 10 (Q)
    const val BIOMETRIC_MANAGER_AUTH_SDK: Int = 30 // Android 11 (R)

    fun canAuthenticateForSdk(
        sdkInt: Int,
        biometricManagerSuccess: Boolean,
        isDeviceSecure: Boolean,
        hasEnrolledFingerprint: Boolean,
    ): Boolean = when {
        sdkInt >= BIOMETRIC_MANAGER_AUTH_SDK -> biometricManagerSuccess
        sdkInt >= DEVICE_CREDENTIAL_PROMPT_SDK -> isDeviceSecure
        sdkInt >= MIN_BIOMETRIC_PROMPT_SDK -> hasEnrolledFingerprint
        else -> false
    }
}
