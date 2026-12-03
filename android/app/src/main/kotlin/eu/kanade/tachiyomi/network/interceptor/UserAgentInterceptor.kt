package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Response

/**
 * Ensures outgoing HTTP requests carry a standard Android Chrome User-Agent header
 * if none was explicitly specified.
 *
 * Required by Mihon/Tachiyomi-compatible extensions in default OkHttpClient.
 */
class UserAgentInterceptor(
    private val defaultUserAgentProvider: () -> String = {
        "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
    }
) : Interceptor {

    constructor(defaultUserAgent: String) : this({ defaultUserAgent })

    override fun intercept(chain: Interceptor.Chain): Response {
        val originalRequest = chain.request()

        return if (originalRequest.header("User-Agent").isNullOrEmpty()) {
            val newRequest =
                originalRequest
                    .newBuilder()
                    .removeHeader("User-Agent")
                    .addHeader("User-Agent", defaultUserAgentProvider())
                    .build()
            chain.proceed(newRequest)
        } else {
            chain.proceed(originalRequest)
        }
    }
}
