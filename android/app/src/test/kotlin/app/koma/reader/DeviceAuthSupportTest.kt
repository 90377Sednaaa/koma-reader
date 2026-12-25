package app.koma.reader

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceAuthSupportTest {
    @Test
    fun `API 24 through 27 always return false even when device is secure`() {
        for (sdk in 24..27) {
            assertFalse(
                "Expected API $sdk to return false",
                DeviceAuthSupport.canAuthenticateForSdk(
                    sdkInt = sdk,
                    biometricManagerSuccess = true,
                    isDeviceSecure = true,
                    hasEnrolledFingerprint = true,
                ),
            )
        }
    }

    @Test
    fun `API 28 requires enrolled fingerprint and rejects PIN-only devices`() {
        assertFalse(
            DeviceAuthSupport.canAuthenticateForSdk(
                sdkInt = 28,
                biometricManagerSuccess = true,
                isDeviceSecure = true,
                hasEnrolledFingerprint = false,
            ),
        )
        assertTrue(
            DeviceAuthSupport.canAuthenticateForSdk(
                sdkInt = 28,
                biometricManagerSuccess = false,
                isDeviceSecure = false,
                hasEnrolledFingerprint = true,
            ),
        )
    }

    @Test
    fun `API 29 uses KeyguardManager isDeviceSecure`() {
        assertTrue(
            DeviceAuthSupport.canAuthenticateForSdk(
                sdkInt = 29,
                biometricManagerSuccess = false,
                isDeviceSecure = true,
                hasEnrolledFingerprint = false,
            ),
        )
        assertFalse(
            DeviceAuthSupport.canAuthenticateForSdk(
                sdkInt = 29,
                biometricManagerSuccess = true,
                isDeviceSecure = false,
                hasEnrolledFingerprint = true,
            ),
        )
    }

    @Test
    fun `API 30 and above use BiometricManager result`() {
        for (sdk in listOf(30, 31, 34, 36)) {
            assertTrue(
                DeviceAuthSupport.canAuthenticateForSdk(
                    sdkInt = sdk,
                    biometricManagerSuccess = true,
                    isDeviceSecure = false,
                    hasEnrolledFingerprint = false,
                ),
            )
            assertFalse(
                DeviceAuthSupport.canAuthenticateForSdk(
                    sdkInt = sdk,
                    biometricManagerSuccess = false,
                    isDeviceSecure = true,
                    hasEnrolledFingerprint = true,
                ),
            )
        }
    }
}
