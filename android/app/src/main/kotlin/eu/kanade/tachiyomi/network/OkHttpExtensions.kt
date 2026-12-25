package eu.kanade.tachiyomi.network

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.CacheControl
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.Source
import okio.buffer
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import rx.Observable
import rx.Producer
import rx.Subscription
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resumeWithException

val jsonMime: MediaType = "application/json; charset=utf-8".toMediaType()

@OptIn(ExperimentalCoroutinesApi::class)
suspend fun Call.await(): Response {
    val callStack = Exception().stackTrace
    return suspendCancellableCoroutine { continuation ->
        enqueue(object : Callback {
            override fun onResponse(call: Call, response: Response) {
                // Atomic onCancellation handler ensures the response body is
                // always closed even on a concurrent cancellation race.
                continuation.resume(response) {
                    response.close()
                }
            }

            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) {
                    val exception = IOException(e.message, e).apply {
                        stackTrace = callStack
                    }
                    continuation.resumeWithException(exception)
                }
            }
        })

        continuation.invokeOnCancellation {
            try {
                cancel()
            } catch (_: Throwable) {}
        }
    }
}

class HttpException(val code: Int) : IOException("HTTP error $code")

suspend fun Call.awaitSuccess(): Response {
    val response = await()
    if (!response.isSuccessful) {
        response.close()
        throw HttpException(response.code)
    }
    return response
}

/**
 * Async RxJava bridge for `extensions-lib` 1.4/1.5 extensions. Unsubscribing
 * immediately cancels the underlying OkHttp [Call], so host timeouts abort
 * in-flight network requests cleanly.
 */
fun Call.asObservable(): Observable<Response> = Observable.unsafeCreate { subscriber ->
    val call = clone()
    val requestArbiter = object : AtomicBoolean(), Producer, Subscription {
        override fun request(n: Long) {
            if (n == 0L || !compareAndSet(false, true)) return
            call.enqueue(object : Callback {
                override fun onResponse(call: Call, response: Response) {
                    if (subscriber.isUnsubscribed) {
                        response.close()
                        return
                    }
                    subscriber.onNext(response)
                    subscriber.onCompleted()
                }

                override fun onFailure(call: Call, e: IOException) {
                    if (!subscriber.isUnsubscribed) {
                        subscriber.onError(e)
                    }
                }
            })
        }

        override fun unsubscribe() {
            call.cancel()
        }

        override fun isUnsubscribed(): Boolean = call.isCanceled()
    }
    subscriber.add(requestArbiter)
    subscriber.setProducer(requestArbiter)
}

fun Call.asObservableSuccess(): Observable<Response> = asObservable().doOnNext { response ->
    if (!response.isSuccessful) {
        response.close()
        throw HttpException(response.code)
    }
}

fun OkHttpClient.newCachelessCallWithProgress(
    request: Request,
    listener: ProgressListener,
    existingSize: Long = 0L,
): Call {
    val progressClient = newBuilder()
        .cache(null)
        .addNetworkInterceptor { chain ->
            val originalResponse = chain.proceed(chain.request())
            originalResponse.newBuilder()
                .body(ProgressResponseBody(originalResponse.body, listener, existingSize))
                .build()
        }
        .build()
    val cachelessRequest = request.newBuilder()
        .cacheControl(CacheControl.FORCE_NETWORK)
        .build()
    return progressClient.newCall(cachelessRequest)
}

private class ProgressResponseBody(
    private val responseBody: ResponseBody,
    private val progressListener: ProgressListener,
    private val existingSize: Long,
) : ResponseBody() {
    private var bufferedSource: BufferedSource? = null

    override fun contentType(): MediaType? = responseBody.contentType()

    override fun contentLength(): Long = responseBody.contentLength()

    override fun source(): BufferedSource {
        return bufferedSource ?: source(responseBody.source()).buffer().also {
            bufferedSource = it
        }
    }

    private fun source(source: Source): Source = object : ForwardingSource(source) {
        var totalBytesRead = existingSize
        val fullLength = contentLength().let { if (it >= 0L) it + existingSize else it }

        override fun read(sink: Buffer, byteCount: Long): Long {
            val bytesRead = super.read(sink, byteCount)
            totalBytesRead += if (bytesRead != -1L) bytesRead else 0L
            progressListener.update(totalBytesRead, fullLength, bytesRead == -1L)
            return bytesRead
        }
    }
}

fun Response.asJsoup(html: String? = null): Document {
    return if (html != null) {
        Jsoup.parse(html, request.url.toString())
    } else {
        Jsoup.parse(use { it.body.string() }, request.url.toString())
    }
}
