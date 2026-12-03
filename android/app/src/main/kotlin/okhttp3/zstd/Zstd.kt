package okhttp3.zstd

import okhttp3.CompressionInterceptor
import okhttp3.UndecodableEncoding
import okio.BufferedSource
import okio.Source

/**
 * Host stub for OkHttp's zstd algorithm.
 *
 * The app has no zstd decoder (OkHttp only ships one from 5.5.0 via the
 * `okhttp-zstd` artifact), so this object is marked [UndecodableEncoding]:
 * [CompressionInterceptor] then leaves `zstd` out of `Accept-Encoding` and the
 * server never sends a body we would silently corrupt.
 *
 * If the extension asks for zstd anyway, fail loudly instead of returning the
 * compressed bytes as if they were content.
 */
object Zstd : CompressionInterceptor.DecompressionAlgorithm, UndecodableEncoding {
    override val encoding: String = "zstd"

    override fun decompress(source: BufferedSource): Source {
        throw UnsupportedOperationException(
            "zstd decoding is not available in the Koma extension host"
        )
    }
}
