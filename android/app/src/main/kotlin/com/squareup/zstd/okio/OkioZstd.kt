package com.squareup.zstd.okio

import okio.Sink
import okio.Source

/**
 * Host stub for `com.squareup.zstd.okio.OkioZstd` (shipped by the `okhttp-zstd`
 * artifact from 5.5.0 onwards).
 *
 * The app has no zstd decoder, and the previous `zstdDecompress` returned its
 * input unchanged - an extension that trusted it decoded compressed bytes as
 * text. Compression stays a passthrough (most callers only send already-plain
 * bytes), decompression now fails loudly.
 */
object OkioZstd {
    @JvmStatic
    fun zstdCompress(sink: Sink): Sink = sink

    @JvmStatic
    fun zstdDecompress(source: Source): Source {
        throw UnsupportedOperationException(
            "zstd decoding is not available in the Koma extension host"
        )
    }
}
