package okhttp3

import okio.BufferedSource
import okio.Source
import okio.buffer

/**
 * Marks a [CompressionInterceptor.DecompressionAlgorithm] whose decoder this
 * host does not implement.
 *
 * The interceptor advertises every algorithm it is handed through
 * `Accept-Encoding`, so advertising one we cannot decode is worse than not
 * advertising it: the server (Cloudflare does exactly this) answers with that
 * encoding, `decompress` returns the still-compressed bytes, and the scraper
 * parses binary garbage into zero results without a single exception.
 */
interface UndecodableEncoding

/**
 * Host implementation of OkHttp's `CompressionInterceptor`, which only exists
 * from OkHttp 5.5.0 onwards. Extension-lib 1.6 extensions reference it directly
 * (`CompressionInterceptor(Gzip, Brotli, Zstd)` in their client builder).
 *
 * Drop-in compatible with the real class: same constructor, same nested
 * `DecompressionAlgorithm` shape.
 */
open class CompressionInterceptor(
    vararg val algorithms: DecompressionAlgorithm
) : Interceptor {

    interface DecompressionAlgorithm {
        fun decompress(source: BufferedSource): Source
        val encoding: String
    }

    /** Only the algorithms we can actually undo are offered to the server. */
    private val decodable: List<DecompressionAlgorithm> =
        algorithms.filterNot { it is UndecodableEncoding }

    override fun intercept(chain: Interceptor.Chain): Response {
        val originalRequest = chain.request()
        val requestBuilder = originalRequest.newBuilder()

        if (originalRequest.header("Accept-Encoding") == null && decodable.isNotEmpty()) {
            val supported = decodable.joinToString(", ") { it.encoding }
            requestBuilder.header("Accept-Encoding", supported)
        }

        val response = chain.proceed(requestBuilder.build())
        val body = response.body ?: return response
        if (originalRequest.method.equals("HEAD", ignoreCase = true) ||
            response.code == 204 ||
            response.code == 304 ||
            body.contentLength() == 0L
        ) {
            return response
        }
        val rawEncoding = response.header("Content-Encoding") ?: return response

        // A response can stack encodings ("gzip, br"). They were applied in
        // that order, so they come off in reverse. Ignore "identity" tokens
        // and verify every remaining encoding is decodable BEFORE touching
        // body.source() so a partial unwrap never corrupts the stream.
        val encodings = rawEncoding.split(',')
            .map { it.trim() }
            .filter { it.isNotEmpty() && !it.equals("identity", ignoreCase = true) }
        if (encodings.isEmpty()) return response

        val chainAlgorithms = ArrayList<DecompressionAlgorithm>(encodings.size)
        for (encoding in encodings.asReversed()) {
            val algorithm = decodable.firstOrNull {
                it.encoding.equals(encoding, ignoreCase = true)
            } ?: return response
            chainAlgorithms.add(algorithm)
        }

        val source: BufferedSource = try {
            var s: BufferedSource = body.source()
            for (algorithm in chainAlgorithms) {
                s = algorithm.decompress(s).buffer()
            }
            s
        } catch (t: Throwable) {
            response.close()
            throw t
        }

        val newBody = object : ResponseBody() {
            override fun contentType(): MediaType? = body.contentType()
            override fun contentLength(): Long = -1L
            override fun source(): BufferedSource = source
        }

        return response.newBuilder()
            .removeHeader("Content-Encoding")
            .removeHeader("Content-Length")
            .body(newBody)
            .build()
    }
}
