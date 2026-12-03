package eu.kanade.tachiyomi.util

import okhttp3.Response
import org.jsoup.Jsoup
import org.jsoup.nodes.Document

/**
 * Returns a Jsoup [Document] for this [Response], closing the response body
 * after reading.
 */
fun Response.asJsoup(html: String? = null): Document {
    val content = html ?: use { it.body.string() }
    return Jsoup.parse(content, request.url.toString())
}
