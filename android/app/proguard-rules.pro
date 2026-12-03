# Disable obfuscation for external compiled extension APK compatibility (matching upstream Mihon release config)
-dontobfuscate
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod

# Kotlin standard library and runtime reflection (used heavily by extension APKs)
-keep class kotlin.** { *; }
-keep interface kotlin.** { *; }
-dontwarn kotlin.**

# Okio (used by OkHttp and dynamically loaded extension APKs)
-keep class okio.** { *; }
-keep interface okio.** { *; }
-dontwarn okio.**

# Tachiyomi / Mihon source-api stubs (dynamically invoked by extensions)
-keep class eu.kanade.tachiyomi.** { *; }
-keep interface eu.kanade.tachiyomi.** { *; }
-keep interface eu.kanade.tachiyomi.source.SourceFactory { *; }
-keep class * implements eu.kanade.tachiyomi.source.SourceFactory { *; }

# Extension host bridging and ART PathClassLoader execution
-keep class app.koma.reader.mihon.** { *; }
-keep interface app.koma.reader.mihon.** { *; }

# OkHttp 4.x (used directly by dynamically loaded extension APKs)
-keep class okhttp3.** { *; }
-keep interface okhttp3.** { *; }
-dontwarn okhttp3.**

# Zstd bridge (com.squareup.zstd.okio.OkioZstd): only extension bytecode calls
# it, so without this keep R8 strips the class and an extension that uses it
# dies with NoClassDefFoundError instead of reaching our implementation.
-keep class com.squareup.zstd.** { *; }
-dontwarn com.squareup.zstd.**

# Jsoup (used directly by dynamically loaded extension APKs)
-keep class org.jsoup.** { *; }
-keep interface org.jsoup.** { *; }
-dontwarn org.jsoup.**

# RxJava 1.x (used by Tachiyomi Source interfaces)
-keep class rx.** { *; }
-keep interface rx.** { *; }
-dontwarn rx.**

# Kotlin Coroutines
-keep class kotlinx.coroutines.** { *; }
-dontwarn kotlinx.coroutines.**

# Injekt dependency injection (used by extension singletons)
-keep class uy.kohesive.injekt.** { *; }
-keep interface uy.kohesive.injekt.** { *; }
-dontwarn uy.kohesive.injekt.**

# AndroidX Preference (used by ConfigurableSource in extensions)
-keep class androidx.preference.** { *; }
-keep interface androidx.preference.** { *; }
-dontwarn androidx.preference.**

# Kotlinx Serialization
-keep class kotlinx.serialization.** { *; }
-keep interface kotlinx.serialization.** { *; }
-keep interface kotlinx.serialization.internal.GeneratedSerializer { *; }
-keep class kotlinx.serialization.internal.PluginHelperInterfacesKt { *; }
-dontwarn kotlinx.serialization.**

# OkHttp Brotli
-keep class okhttp3.brotli.** { *; }
-keep interface okhttp3.brotli.** { *; }
-dontwarn okhttp3.brotli.**
