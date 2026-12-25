package eu.kanade.tachiyomi.network

/**
 * Mihon-compatible download progress listener for [newCachelessCallWithProgress].
 */
interface ProgressListener {
    fun update(bytesRead: Long, contentLength: Long, done: Boolean)
}
