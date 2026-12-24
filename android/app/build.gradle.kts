plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

import java.util.Properties
import java.io.FileInputStream

// Release signing credentials from android/key.properties (gitignored).
// Missing file falls back to the debug keystore so local/dev builds keep
// working on machines that never configured a release key.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "app.koma.reader"
    // flutter_secure_storage ships AAR metadata that requires compiling against SDK 37;
    // flutter.compileSdkVersion is still 36 on Flutter 3.50.4.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "app.koma.reader"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = "${flutter.versionName}"
    }

    buildTypes {
        release {
            val requireReleaseSigning = project.findProperty("requireReleaseSigning")?.toString()?.toBoolean() ?: false
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.create("release") {
                    keyAlias = keystoreProperties["keyAlias"] as String?
                    keyPassword = keystoreProperties["keyPassword"] as String?
                    // storeFile is relative to the project root (android/),
                    // like key.properties itself.
                    storeFile = keystoreProperties["storeFile"]?.let { rootProject.file(it) }
                    storePassword = keystoreProperties["storePassword"] as String?
                }
            } else if (requireReleaseSigning) {
                throw GradleException("Release signing is required (-PrequireReleaseSigning=true) but android/key.properties was not found.")
            } else {
                // Local dev fallback when key.properties is absent.
                signingConfigs.getByName("debug")
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("com.squareup.okhttp3:okhttp:5.5.1")
    implementation("com.squareup.okhttp3:okhttp-brotli:5.5.1")
    implementation("com.squareup.okhttp3:okhttp-zstd:5.5.1")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json-okio:1.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-protobuf:1.13.0")
    implementation("org.jsoup:jsoup:1.24.1")
    implementation("io.reactivex:rxjava:1.3.8")
    implementation("androidx.preference:preference-ktx:1.2.1")
    // WebSettingsCompat.setUserAgentMetadata: the hidden Cloudflare solver
    // rewrites Sec-CH-UA hints to match the spoofed User-Agent. Without it the
    // hints keep advertising "Android WebView" and a challenged site can tell
    // the UA string is a lie. Also brings WebViewCompat/ScriptHandler.
    implementation("androidx.webkit:webkit:1.18.0")
    implementation("uy.kohesive.injekt:injekt-core:1.16.1")

    // Pure-JVM unit tests for the Cloudflare solver's decision logic
    // (SolveGate / FailureMemo / ClientHints). No Robolectric: these classes
    // deliberately avoid android.* so they stay testable off-device.
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
