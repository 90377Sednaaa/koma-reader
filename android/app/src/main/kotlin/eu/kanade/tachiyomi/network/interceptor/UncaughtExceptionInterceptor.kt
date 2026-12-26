package eu.kanade.tachiyomi.network.interceptor

import android.util.Log
import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException

/**
 * Catches any uncaught exceptions from later in the chain and rethrows as a non-fatal
 * IOException to avoid crashing background threads or the app runtime.
 *
 * Required by Mihon/Tachiyomi-compatible extensions in default OkHttpClient.
 */
class UncaughtExceptionInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response =
        try {
            chain.proceed(chain.request())
        } catch (e: Exception) {
            if (e is IOException) {
                throw e
            } else {
                val topFrame = e.stackTrace.firstOrNull()?.let { " at ${it.className}.${it.methodName}:${it.lineNumber}" } ?: ""
                Log.w(
                    "UncaughtException",
                    "Interceptor failed for ${chain.request().url}: ${e.javaClass.simpleName}: ${e.message}$topFrame",
                    e,
                )
                throw IOException("${e.javaClass.simpleName}: ${e.message ?: e.toString()}$topFrame", e)
            }
        }
}
