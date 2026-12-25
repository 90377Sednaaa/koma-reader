package eu.kanade.tachiyomi.source.model

import kotlinx.serialization.json.JsonObject
import java.io.Serializable

interface SChapter : Serializable {
    var url: String
    var name: String
    var date_upload: Long
    var chapter_number: Float
    var scanlator: String?
    var memo: JsonObject

    fun copy(): SChapter = SChapterImpl().also {
        it.url = url
        it.name = name
        it.date_upload = date_upload
        it.chapter_number = chapter_number
        it.scanlator = scanlator
        it.memo = memo
    }

    fun copyFrom(other: SChapter) {
        name = other.name
        url = other.url
        date_upload = other.date_upload
        chapter_number = other.chapter_number
        scanlator = other.scanlator
        if (other.memo.isNotEmpty()) memo = other.memo
    }

    companion object {
        fun create(): SChapter = SChapterImpl()
    }
}

class SChapterImpl : SChapter {
    override var url: String = ""
    override var name: String = ""
    override var date_upload: Long = 0L
    override var chapter_number: Float = -1f
    override var scanlator: String? = null
    override var memo: JsonObject = JsonObject(emptyMap())

    override fun copy(): SChapter = SChapterImpl().also {
        it.url = url
        it.name = name
        it.date_upload = date_upload
        it.chapter_number = chapter_number
        it.scanlator = scanlator
        it.memo = memo
    }
}
