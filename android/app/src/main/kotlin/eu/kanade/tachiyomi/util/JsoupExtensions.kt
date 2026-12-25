package eu.kanade.tachiyomi.util

import okhttp3.Response
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element

/**
 * Returns a Jsoup [Document] for this [Response], closing the response body
 * after reading.
 */
fun Response.asJsoup(html: String? = null): Document {
    val content = html ?: use { it.body.string() }
    return Jsoup.parse(content, request.url.toString())
}

fun Element.selectText(css: String, defaultValue: String? = null): String? {
    return selectFirst(css)?.text()?.trim()?.ifEmpty { null } ?: defaultValue
}

fun Element.selectInt(css: String, defaultValue: Int = 0): Int {
    return selectFirst(css)?.text()?.trim()?.toIntOrNull() ?: defaultValue
}

fun Element.attrOrText(css: String): String {
    return if (css != "text") attr(css) else text()
}
